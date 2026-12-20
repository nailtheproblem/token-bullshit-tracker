#import "History.h"
#import "LogReader.h"
#include <fcntl.h>
#include <sqlite3.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

@implementation HistorySeries
@end
@implementation History
@end

// Each source owns its database. Only numeric counters, a numeric event key,
// model name and file metadata persist. No paths, prompts or account identifiers.
typedef struct {
    sqlite3 *db;
    sqlite3_stmt *present, *find, *remove, *save, *add;
    LogBuffer *buffer;
} Index;

static BOOL run(sqlite3 *db, const char *sql) {
    return sqlite3_exec(db, sql, NULL, NULL, NULL) == SQLITE_OK;
}
static BOOL prepare(sqlite3 *db, sqlite3_stmt **out, const char *sql) {
    return sqlite3_prepare_v2(db, sql, -1, out, NULL) == SQLITE_OK;
}
static BOOL execute(sqlite3_stmt *s) {
    int result = sqlite3_step(s);
    sqlite3_reset(s);
    return result == SQLITE_DONE;
}
static BOOL openIndex(Index *index, NSString *path) {
    if (sqlite3_open_v2(path.fileSystemRepresentation, &index->db,
                        SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX,
                        NULL) != SQLITE_OK)
        return NO;
    sqlite3 *db = index->db;
    sqlite3_busy_timeout(db, 2500);
    // Dirty hours persist through a cancelled first import. Include the other
    // copies of a key if removing a file changes the winning record's hour.
    return run(db,
               "PRAGMA cache_size=-2048; PRAGMA temp_store=FILE; PRAGMA synchronous=NORMAL;"
               "CREATE TABLE IF NOT EXISTS logs(f INTEGER PRIMARY KEY, cursor BLOB, invalid INTEGER,"
               " fingerprint INTEGER);"
               "CREATE TABLE IF NOT EXISTS events(f INTEGER, h INTEGER, ms INTEGER, k BLOB, model TEXT,"
               " i INTEGER, c INTEGER, o INTEGER);"
               "CREATE UNIQUE INDEX IF NOT EXISTS by_file ON events(f,k);"
               "CREATE INDEX IF NOT EXISTS by_hour ON events(h);"
               "CREATE INDEX IF NOT EXISTS by_key ON events(k) WHERE k IS NOT NULL;"
               "CREATE TABLE IF NOT EXISTS totals(h INTEGER, model TEXT, i INTEGER, c INTEGER, o INTEGER,"
               " n INTEGER, PRIMARY KEY(h, model)) WITHOUT ROWID;"
               "CREATE TABLE IF NOT EXISTS dirty(h INTEGER PRIMARY KEY);"
               "CREATE TEMP TABLE present(f INTEGER PRIMARY KEY);"
               "CREATE TEMP TRIGGER added AFTER INSERT ON events BEGIN"
               " INSERT INTO dirty VALUES(new.h) ON CONFLICT DO NOTHING;"
               " INSERT INTO dirty SELECT h FROM events WHERE k=new.k AND h!=new.h ON CONFLICT DO NOTHING; "
               "END;"
               "CREATE TEMP TRIGGER changed AFTER UPDATE ON events BEGIN"
               " INSERT INTO dirty VALUES(old.h) ON CONFLICT DO NOTHING;"
               " INSERT INTO dirty VALUES(new.h) ON CONFLICT DO NOTHING;"
               " INSERT INTO dirty SELECT h FROM events WHERE k=new.k AND h!=new.h ON CONFLICT DO NOTHING; "
               "END;"
               "CREATE TEMP TRIGGER removed AFTER DELETE ON events BEGIN"
               " INSERT INTO dirty VALUES(old.h) ON CONFLICT DO NOTHING;"
               " INSERT INTO dirty SELECT h FROM events WHERE k=old.k AND h!=old.h ON CONFLICT DO NOTHING; "
               "END;"
               "BEGIN IMMEDIATE;") &&
           prepare(db, &index->present, "INSERT OR IGNORE INTO present VALUES(?)") &&
           prepare(db, &index->find, "SELECT cursor,invalid,fingerprint FROM logs WHERE f=?") &&
           prepare(db, &index->remove, "DELETE FROM events WHERE f=?") &&
           prepare(db, &index->save, "INSERT OR REPLACE INTO logs VALUES(?,?,?,?)") &&
           // A keyed event only needs one representative per file. A null key
           // deliberately leaves every unidentifiable increment independent.
           prepare(db, &index->add,
                   "INSERT INTO events VALUES(?,?,?,?,?,?,?,?)"
                   " ON CONFLICT(f,k) DO UPDATE SET h=excluded.h,ms=excluded.ms,model=excluded.model,"
                   " i=excluded.i,c=excluded.c,o=excluded.o"
                   " WHERE (excluded.ms,excluded.model,-(excluded.i+excluded.c+excluded.o))"
                   " < (events.ms,events.model,-(events.i+events.c+events.o))");
}
static void closeIndex(Index *index) {
    sqlite3_finalize(index->add);
    sqlite3_finalize(index->save);
    sqlite3_finalize(index->remove);
    sqlite3_finalize(index->find);
    sqlite3_finalize(index->present);
    sqlite3_close(index->db);
    free(index->buffer);
}

// A log may have been rewritten to a *larger* size between visits. Check both
// ends of the indexed prefix before treating a size increase as an append.
static BOOL fingerprint(int fd, Count size, Count *result) {
    uint64_t hash = 14695981039346656037ULL;
    unsigned char buffer[256];
    BOOL ok = YES;
    for (int i = 0; i < 2; i++) {
        ssize_t n = MIN(size, (Count)sizeof buffer);
        if (pread(fd, buffer, n, i ? size - n : 0) != n) {
            ok = NO;
            break;
        }
        for (int j = 0; j < n; j++)
            hash = (hash ^ buffer[j]) * 1099511628211ULL;
    }
    *result = (Count)hash;
    return ok;
}
static BOOL usable(Event e) {
    return e.ms > 0 && e.total > 0 && e.cached >= 0 && e.input >= 0 && e.output >= 0 &&
           e.total - e.cached - e.output == e.input;
}
static BOOL insertBatch(sqlite3_stmt *s, Count inode, BOOL claude, NSData *data, Count *invalid) {
    const Event *events = data.bytes;
    for (NSUInteger i = 0; i < data.length / sizeof(Event); i++) {
        Event e = events[i];
        if (!e.total && !e.input && !e.cached && !e.output)
            continue; // Quota-only observations carry no volume.
        if (!usable(e)) {
            (*invalid)++;
            continue;
        }
        sqlite3_bind_int64(s, 1, inode);
        sqlite3_bind_int64(s, 2, e.ms / 3600000);
        sqlite3_bind_int64(s, 3, e.ms);
        if (claude && e.cumulative)
            sqlite3_bind_int64(s, 4, e.cumulative);
        else if (e.cumulative) {
            char key[144];
            snprintf(key, sizeof key, "%lld:%lld:%s", e.ms, e.cumulative, e.model);
            sqlite3_bind_text(s, 4, key, -1, SQLITE_TRANSIENT);
        } else
            sqlite3_bind_null(s, 4);
        sqlite3_bind_text(s, 5, e.model, -1, SQLITE_TRANSIENT);
        sqlite3_bind_int64(s, 6, e.input);
        sqlite3_bind_int64(s, 7, e.cached);
        sqlite3_bind_int64(s, 8, e.output);
        if (!execute(s))
            return NO;
    }
    return YES;
}
static void closeDescriptor(int *fd) {
    if (*fd >= 0)
        close(*fd);
}
static BOOL indexFile(Index *index, FTSENT *file, BOOL claude, History *result, BOOL (^cancel)(void)) {
    LogCursor current = logIdentity(file->fts_statp), saved = {0};
    sqlite3_bind_int64(index->present, 1, current.inode);
    if (!execute(index->present))
        return NO;
    if (!sqlite3_changes(index->db))
        return YES; // Hard link or move during the scan.
    result.files++;
    sqlite3_stmt *s = index->find;
    sqlite3_bind_int64(s, 1, current.inode);
    int found = sqlite3_step(s);
    __block Count invalid = 0;
    Count signature = 0, actual = 0;
    if (found == SQLITE_ROW && sqlite3_column_bytes(s, 0) == sizeof saved) {
        memcpy(&saved, sqlite3_column_blob(s, 0), sizeof saved);
        saved.model[sizeof saved.model - 1] = 0;
        invalid = sqlite3_column_int64(s, 1);
        signature = sqlite3_column_int64(s, 2);
    }
    sqlite3_reset(s);
    if (found != SQLITE_ROW && found != SQLITE_DONE)
        return NO;
    BOOL resume = canResumeLog(saved, current);
    if (resume && saved.size == current.size)
        return YES;
    // Archive moves can race the directory walk. One open descriptor keeps
    // the prefix checks and the actual read on the same file through a move.
    int fd __attribute__((cleanup(closeDescriptor))) =
        open(file->fts_path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        if (errno != ENOENT)
            return NO;
        // Allow this inode to be visited again under archived_sessions.
        result.files--;
        sqlite3_stmt *forget = NULL;
        if (!prepare(index->db, &forget, "DELETE FROM present WHERE f=?"))
            return NO;
        sqlite3_bind_int64(forget, 1, current.inode);
        BOOL ok = execute(forget);
        sqlite3_finalize(forget);
        return ok;
    }
    struct stat info;
    if (fstat(fd, &info) < 0 || !S_ISREG(info.st_mode) || info.st_ino != file->fts_statp->st_ino)
        return NO;
    if (resume && (!fingerprint(fd, saved.size, &actual) || signature != actual))
        resume = NO;
    if (!resume) {
        if (found == SQLITE_ROW) {
            sqlite3_bind_int64(index->remove, 1, current.inode);
            if (!execute(index->remove))
                return NO;
        }
        saved = (LogCursor){.inode = current.inode, .birth = current.birth};
        invalid = 0;
    }
    if (!index->buffer)
        index->buffer = malloc(sizeof(LogBuffer));
    if (!index->buffer)
        return NO;
    NSMutableData *data = [NSMutableData data];
    Count bytes = 0;
    BOOL (^batch)(NSData *) = ^BOOL(NSData *records) {
        return insertBatch(index->add, current.inode, claude, records, &invalid);
    };
    if (!readLog(fd, current, &saved, claude, NO, index->buffer, data, &bytes, cancel, batch) ||
        !batch(data) || !fingerprint(fd, current.size, &signature))
        return NO;
    result.bytes += bytes;
    s = index->save;
    sqlite3_bind_int64(s, 1, current.inode);
    sqlite3_bind_blob(s, 2, &saved, sizeof saved, SQLITE_TRANSIENT);
    sqlite3_bind_int64(s, 3, invalid);
    sqlite3_bind_int64(s, 4, signature);
    return execute(s);
}

static void appendRow(NSMutableDictionary *series, Provider source, NSString *model, HistoryRow row) {
    HistorySeries *group = series[model];
    if (!group) {
        series[model] = group = [HistorySeries new];
        group.model = model;
        group.source = source;
        group.rows = [NSMutableData data];
    }
    [group.rows appendBytes:&row length:sizeof row];
}
static BOOL finishIndex(Index *index, Provider source, History *result, NSMutableDictionary *series) {
    sqlite3 *db = index->db;
    // The order mirrors the live parser. A duplicate of a Claude response can
    // occur in another hour. Pick the earliest, then a deterministic tie-break.
    if (!run(db, "DELETE FROM events WHERE f IN (SELECT f FROM logs EXCEPT SELECT f FROM present);"
                 "DELETE FROM logs WHERE f NOT IN present;"
                 "DELETE FROM totals WHERE h IN dirty;"
                 "INSERT INTO totals SELECT h,model,sum(i),sum(c),sum(o),count(*) FROM events e"
                 " WHERE h IN dirty AND (k IS NULL OR e.rowid=(SELECT rowid FROM events WHERE k=e.k"
                 " ORDER BY ms,model,i+c+o DESC,f,rowid LIMIT 1)) GROUP BY h,model;"
                 "DELETE FROM dirty; COMMIT;"))
        return NO;
    sqlite3_stmt *s = NULL;
    if (!prepare(db, &s, "SELECT sum(invalid) FROM logs"))
        return NO;
    BOOL ok = sqlite3_step(s) == SQLITE_ROW;
    if (ok)
        result.excluded += sqlite3_column_int64(s, 0);
    sqlite3_finalize(s);
    if (!ok || !prepare(db, &s, "SELECT h,model,i,c,o,n FROM totals ORDER BY h,model"))
        return NO;
    int status;
    while ((status = sqlite3_step(s)) == SQLITE_ROW) {
        const char *text = (const char *)sqlite3_column_text(s, 1);
        NSString *model = text ? [NSString stringWithUTF8String:text] : nil;
        if (!model.length)
            continue;
        HistoryRow row = {sqlite3_column_int64(s, 0),
                          {sqlite3_column_int64(s, 2), sqlite3_column_int64(s, 3),
                           sqlite3_column_int64(s, 4), sqlite3_column_int64(s, 5)}};
        appendRow(series, source, model, row);
    }
    sqlite3_finalize(s);
    return status == SQLITE_DONE;
}

static BOOL indexLogs(Provider source, History *result, NSMutableDictionary *series, BOOL (^cancel)(void),
                      HistoryProgress progress) {
    NSString *path = [cachePath() stringByAppendingFormat:@"/history-v2-%@.sqlite3", providerName(source)];
    // Wait across all checkpoints, rather than losing a complete provider when
    // another process holds a write transaction during the initial import.
    NSString *lockPath = [path stringByAppendingString:@".lock"];
    int fd __attribute__((cleanup(closeDescriptor))) =
        open(lockPath.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0)
        return NO;
    while (flock(fd, LOCK_EX | (cancel ? LOCK_NB : 0)) < 0) {
        if (errno == EINTR)
            continue;
        if (errno != EWOULDBLOCK || !cancel || cancel())
            return NO;
        usleep(50000);
    }
    if (cancel && cancel())
        return NO;
    __block Index index = {0};
    __block BOOL ok = openIndex(&index, path);
    if (ok) {
        __block Count checkpoint = result.bytes;
        __block int files = result.files;
        int failures = visitLogs(source, YES, ^BOOL(FTSENT *file) {
            if (cancel && cancel())
                return NO;
            ok = indexFile(&index, file, source == Claude, result, cancel);
            if (progress)
                progress(source, result.files, result.bytes);
            // Checkpoint only at complete file boundaries. Cancellation rolls
            // back the current batch without losing earlier checkpoints.
            if (ok && result.bytes - checkpoint >= 128 * 1024 * 1024) {
                ok = run(index.db, "COMMIT; BEGIN IMMEDIATE;");
                checkpoint = result.bytes;
            }
            return ok;
        });
        if (failures || (cancel && cancel()))
            ok = NO;
        if (ok && files == result.files && progress)
            progress(source, result.files, result.bytes);
        if (ok)
            ok = finishIndex(&index, source, result, series);
    }
    closeIndex(&index);
    return ok;
}

// Gemini's sources are small snapshots with generation-level de-duplication.
// Accumulate one file at a time to avoid retaining an entire CLI transcript.
static void geminiHistory(Provider source, History *result, NSMutableDictionary *series,
                          BOOL (^cancel)(void), HistoryProgress progress) {
    __block ScanStats stats = {0};
    NSMutableDictionary *groups = [NSMutableDictionary dictionary];
    void (^collect)(NSData *) = ^(NSData *data) {
        const Event *events = data.bytes;
        for (NSUInteger i = 0; i < data.length / sizeof(Event); i++) {
            Event e = events[i];
            if (!usable(e)) {
                result.excluded++;
                continue;
            }
            NSString *name = [NSString stringWithUTF8String:e.model];
            NSMutableDictionary *hours = groups[name];
            if (!hours)
                groups[name] = hours = [NSMutableDictionary dictionary];
            NSNumber *hour = @(e.ms / 3600000);
            NSMutableData *sum = hours[hour];
            if (!sum)
                hours[hour] = sum = [NSMutableData dataWithLength:sizeof(Volume)];
            addVolume(sum.mutableBytes, (Volume){e.input, e.cached, e.output, 1});
        }
    };
    if (source == Gemini) {
        NSMutableData *data = [NSMutableData data];
        importGemini(data, &stats, NO);
        collect(data);
    } else {
        int failures = visitLogs(source, YES, ^BOOL(FTSENT *file) {
            if (cancel && cancel())
                return NO;
            NSMutableData *data = [NSMutableData data];
            appendGeminiFile([NSString stringWithUTF8String:file->fts_path], data, &stats);
            collect(data);
            return YES;
        });
        stats.errors += failures;
    }
    result.files += stats.files;
    result.bytes += stats.bytes;
    result.errors += stats.errors;
    if (progress)
        progress(source, result.files, result.bytes);
    for (NSString *model in groups) {
        NSDictionary<NSNumber *, NSData *> *hours = groups[model];
        for (NSNumber *hour in [hours.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            Volume v = *(const Volume *)[hours[hour] bytes];
            appendRow(series, source, model, (HistoryRow){hour.longLongValue, v});
        }
    }
}

History *readHistory(NSInteger filter, BOOL (^cancel)(void), HistoryProgress progress) {
    History *result = [History new];
    NSMutableArray *all = [NSMutableArray array];
    [NSFileManager.defaultManager createDirectoryAtPath:cachePath()
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
    for (Provider source = Codex; source < SourceCount; source++) {
        if (filter != AllSources && filter != source)
            continue;
        @autoreleasepool {
            if (cancel && cancel())
                return nil;
            int errors = result.errors;
            NSMutableDictionary *series = [NSMutableDictionary dictionary];
            if (source == Codex || source == Claude) {
                if (!indexLogs(source, result, series, cancel, progress)) {
                    result.errors++;
                    [series removeAllObjects];
                }
            } else
                geminiHistory(source, result, series, cancel, progress);
            if (cancel && cancel())
                return nil;
            if (result.errors != errors)
                result.failedSources |= 1u << source;
            for (NSString *name in [series.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
                HistorySeries *group = series[name];
                const HistoryRow *rows = group.rows.bytes;
                if (!result.firstHour || result.firstHour > rows[0].hour)
                    result.firstHour = rows[0].hour;
                result.lastHour =
                    MAX(result.lastHour, rows[group.rows.length / sizeof(HistoryRow) - 1].hour);
                [all addObject:group];
            }
        }
    }
    result.series = all;
    return result;
}
