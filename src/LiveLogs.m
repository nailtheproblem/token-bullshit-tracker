#import "LiveLogs.h"
#include <fcntl.h>
#include <sys/clonefile.h>
#include <sys/stat.h>
#include <unistd.h>

// A log may have been rewritten to a *larger* size between visits. Check both
// ends of the indexed prefix before treating a size increase as an append.
BOOL logFingerprint(int fd, Count size, Count *result) {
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
static int compare(const void *a, const void *b) {
    const Event *x = a, *y = b;
    if (x->ms != y->ms)
        return x->ms < y->ms ? -1 : 1;
    if (x->cumulative != y->cumulative)
        return x->cumulative < y->cumulative ? -1 : 1;
    int model = strncmp(x->model, y->model, sizeof x->model);
    if (model)
        return model;
    return x->total > y->total ? -1 : x->total < y->total;
}

static void sink(EventRun *heap, NSUInteger n, NSUInteger i) {
    for (NSUInteger left = i * 2 + 1; left < n; left = i * 2 + 1) {
        NSUInteger next = left;
        if (left + 1 < n && compare(heap[left + 1].cursor, heap[left].cursor) < 0)
            next++;
        if (compare(heap[i].cursor, heap[next].cursor) <= 0)
            break;
        EventRun tmp = heap[i];
        heap[i] = heap[next];
        heap[next] = tmp;
        i = next;
    }
}
// Only unsorted runs need sorting. Merge concurrent sessions without copying
// all events into one growing allocation or sorting the whole account again.
@implementation LiveLogs {
    NSMutableArray<NSData *> *_owners;
    NSMutableData *_runs;
}
- (instancetype)init {
    if ((self = [super init])) {
        _owners = [NSMutableArray array];
        _runs = [NSMutableData data];
        _files = [NSMutableDictionary dictionary];
    }
    return self;
}
- (void)add:(NSData *)data offset:(NSUInteger)offset {
    if (offset >= data.length)
        return;
    NSUInteger count = (data.length - offset) / sizeof(Event);
    const Event *a = (const Event *)((const char *)data.bytes + offset);
    for (NSUInteger i = 1; i < count; i++) {
        if (compare(a + i - 1, a + i) > 0) {
            NSMutableData *sorted = [NSMutableData dataWithBytes:a length:count * sizeof(Event)];
            qsort(sorted.mutableBytes, count, sizeof(Event), compare);
            data = sorted;
            a = data.bytes;
            break;
        }
    }
    EventRun run = {a, a + count};
    [_owners addObject:data];
    [_runs appendBytes:&run length:sizeof run];
}
- (EventRun *)heap:(NSUInteger *)length {
    *length = _runs.length / sizeof(EventRun);
    EventRun *heap = _runs.mutableBytes;
    for (NSUInteger i = *length / 2; i > 0; i--)
        sink(heap, *length, i - 1);
    return heap;
}
@end
BOOL nextEvent(EventRun *heap, NSUInteger *length, Event *out) {
    if (!*length)
        return NO;
    *out = *heap[0].cursor++;
    if (heap[0].cursor == heap[0].end) {
        (*length)--;
        if (!*length)
            return YES;
        heap[0] = heap[*length];
    }
    if (*length > 1)
        sink(heap, *length, 0);
    return YES;
}

typedef struct {
    LogCursor cursor;
    uint64_t version;
    Count signature;
} Header;
// v1.9 and earlier omitted tier and turn evidence. Rebuild the disposable
// per-file cache once, including for files that have not grown since then.
static const uint64_t format = 0x5442544c4f470002ULL;
typedef struct {
    Count birth, mtime, size;
    NSUInteger end;
    Count signature;
} Checkpoint;
@interface LiveFile : NSObject {
  @public
    LogCursor identity;
    NSString *filePath;
    NSData *data;
    Count bytes, signature, resumedSize, resumedSignature;
    NSUInteger start;
    BOOL claude, limits, failed;
}
@end
@implementation LiveFile
@end

// Keep the published cache immutable for concurrent CLI/app readers. On
// clone-capable volumes, only the header and new events need dirty pages.
// A racing publisher, unsupported volume or failed write falls back to the
// ordinary full atomic write. Never append in place to a mapped cache.
static NSData *publishAppend(NSString *path, NSData *cached, const Header *header, NSData *events) {
    int source = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (source < 0)
        return nil;
    struct stat st;
    Header prior;
    NSString *temporary = [path stringByAppendingFormat:@".%@.tmp", NSUUID.UUID.UUIDString];
    const char *tmp = temporary.fileSystemRepresentation;
    BOOL cloned = !fstat(source, &st) && S_ISREG(st.st_mode) && st.st_size == (off_t)cached.length &&
                  pread(source, &prior, sizeof prior, 0) == sizeof prior &&
                  !memcmp(&prior, cached.bytes, sizeof prior) && !fclonefileat(source, AT_FDCWD, tmp, 0);
    close(source);
    if (!cloned)
        return nil;
    int fd = open(tmp, O_WRONLY | O_CLOEXEC | O_NOFOLLOW);
    BOOL ok = fd >= 0 && pwrite(fd, header, sizeof *header, 0) == sizeof *header;
    if (ok && events.length)
        ok = pwrite(fd, events.bytes, events.length, st.st_size) == (ssize_t)events.length;
    if (fd >= 0 && close(fd))
        ok = NO;
    if (ok) {
        NSData *mapped = [NSData dataWithContentsOfFile:temporary
                                                options:NSDataReadingMappedAlways
                                                  error:nil];
        if (mapped && mapped.length == cached.length + events.length &&
            !rename(tmp, path.fileSystemRepresentation))
            return mapped;
    }
    unlink(tmp);
    return nil;
}

static NSData *readFile(LiveFile *item, NSString *dir, LogBuffer **scratch) {
    LogCursor now = item->identity;
    NSUInteger *start = &item->start;
    NSString *path = [dir stringByAppendingFormat:@"/%llu.bin", (unsigned long long)now.inode];
    NSData *cached = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    Header h = {0};
    if (cached.length >= sizeof h && (cached.length - sizeof h) % sizeof(Event) == 0)
        memcpy(&h, cached.bytes, sizeof h);
    BOOL resume = h.version == format && canResumeLog(h.cursor, now);
    *start = sizeof h;
    if (resume && h.cursor.size == now.size) {
        item->signature = h.signature;
        return cached;
    }
    int fd = open(item->filePath.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0)
        return nil;
    struct stat info;
    Count actual;
    if (fstat(fd, &info) < 0 || !S_ISREG(info.st_mode) || (Count)info.st_ino != now.inode) {
        close(fd);
        return nil;
    }
    if (resume && (!logFingerprint(fd, h.cursor.size, &actual) || actual != h.signature))
        resume = NO;
    if (resume) {
        item->resumedSize = h.cursor.size;
        item->resumedSignature = h.signature;
    }
    // For small caches a complete atomic write is cheaper than a second
    // mapping. Larger appends parse only the suffix into writable memory.
    BOOL delta = resume && cached.length >= 512 * 1024;
    NSMutableData *data = delta    ? [NSMutableData data]
                          : resume ? [cached mutableCopy]
                                   : [NSMutableData dataWithLength:sizeof h];
    if (!resume)
        h = (Header){.version = format, .cursor = {.inode = now.inode, .birth = now.birth}};
    h.cursor.model[sizeof h.cursor.model - 1] = 0;
    if (!*scratch)
        *scratch = malloc(sizeof(LogBuffer));
    BOOL ok =
        *scratch &&
        readLog(fd, now, &h.cursor, item->claude, item->limits, *scratch, data, &item->bytes, nil, nil) &&
        logFingerprint(fd, now.size, &h.signature);
    close(fd);
    if (!ok)
        return nil;
    item->signature = h.signature;
    if (delta) {
        NSData *published = publishAppend(path, cached, &h, data);
        if (published)
            return published;
        NSMutableData *full = [cached mutableCopy];
        [full appendData:data];
        data = full;
    }
    memcpy(data.mutableBytes, &h, sizeof h);
    if (![data writeToFile:path atomically:YES])
        item->failed = YES;
    return data;
}

// A small number of workers parse independent files. Each has its own scratch
// buffer, allocated only if a cache missed. The common single append stays serial.
static void readFiles(NSArray<LiveFile *> *jobs, NSString *dir) {
    NSUInteger count = jobs.count;
    if (!count)
        return;
    NSUInteger workers = count < 8 ? 1 : MIN(4, NSProcessInfo.processInfo.activeProcessorCount);
    void (^work)(size_t) = ^(size_t lane) {
        LogBuffer *scratch = NULL;
        for (NSUInteger i = lane; i < count; i += workers) {
            @autoreleasepool {
                LiveFile *item = jobs[i];
                item->data = readFile(item, dir, &scratch);
            }
        }
        free(scratch);
    };
    if (workers == 1)
        work(0);
    else
        dispatch_apply(workers, DISPATCH_APPLY_AUTO, work);
}

LiveLogs *liveLogs(Provider source, NSString *dir, NSDictionary *previous, Count latest, ScanStats *stats,
                   BOOL *incremental) {
    LiveLogs *logs = [LiveLogs new];
    NSMutableArray<LiveFile *> *jobs = [NSMutableArray array];
    __block NSUInteger retained = 0;
    int failures = visitLogs(source, NO, ^BOOL(FTSENT *file) {
        LogCursor now = logIdentity(file->fts_statp);
        NSNumber *inode = @(now.inode);
        if (logs.files[inode])
            return YES;
        NSData *saved = previous[inode];
        const Checkpoint *old = saved.bytes;
        if (old) {
            retained++;
            if (old->birth == now.birth && old->mtime == now.mtime && old->size == now.size) {
                logs.files[inode] = saved;
                return YES;
            }
        }
        logs.files[inode] = NSData.data;
        LiveFile *item = [LiveFile new];
        item->identity = now;
        item->filePath = [NSString stringWithUTF8String:file->fts_path];
        item->claude = source == Claude;
        item->limits =
            source == Claude && !strncmp(file->fts_name, "events.", 7) && strstr(file->fts_name, ".log");
        if (item->filePath)
            [jobs addObject:item];
        else
            stats->errors++;
        return YES;
    });
    stats->errors += failures;
    readFiles(jobs, dir);
    BOOL appendOnly = previous && retained == previous.count;
    for (LiveFile *item in jobs) {
        stats->bytes += item->bytes;
        if (item->failed || !item->data)
            stats->errors++;
        if (!item->data)
            continue;
        LogCursor now = item->identity;
        NSNumber *inode = @(now.inode);
        NSData *saved = previous[inode];
        const Checkpoint *old = saved.bytes;
        Checkpoint entry = {now.birth, now.mtime, now.size, item->data.length, item->signature};
        logs.files[inode] = [NSData dataWithBytes:&entry length:sizeof entry];
        NSUInteger start = item->start;
        // Another process can publish a new cache between our scans. Only
        // trust a delta when this reader verified the exact previous prefix.
        if (old && (now.birth != old->birth || now.size <= old->size || item->resumedSize != old->size ||
                    item->resumedSignature != old->signature || old->end < start || old->end > entry.end ||
                    (old->end - start) % sizeof(Event)))
            appendOnly = NO;
        if (previous && !appendOnly)
            continue;
        if (old)
            start = old->end;
        if (appendOnly) {
            const Event *events = (const Event *)((const char *)item->data.bytes + start);
            for (NSUInteger i = 0; i < (entry.end - start) / sizeof(Event); i++)
                if (events[i].ms <= latest) {
                    appendOnly = NO;
                    break;
                }
        }
        [logs add:item->data offset:start];
    }
    if (previous && (!appendOnly || stats->errors)) {
        // A deletion, replacement, late sample or changed winner invalidates
        // the cursor. Rebuild from the per-file caches, never a partial prefix.
        [jobs removeAllObjects];
        logs = nil;
        return liveLogs(source, dir, nil, 0, stats, incremental);
    }
    stats->files = (int)logs.files.count;
    *incremental = appendOnly;
    return logs;
}
