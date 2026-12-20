#import "Usage.h"
#include <fcntl.h>
#include <fts.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#import "CodexResets.h"
#import "LogReader.h"
static int errors, files;
static Count bytes;
static LogBuffer liveBuffer;
static id obj(id x) {
    return [x isKindOfClass:NSDictionary.class] ? x : nil;
}
static Count value(id x) {
    return [x isKindOfClass:NSNumber.class] ? [x longLongValue] : 0;
}
Count timestamp(NSString *str) {
    if (![str isKindOfClass:NSString.class])
        return 0;
    const char *s = str.UTF8String;
    struct tm t = {0};
    const char *end = strptime(s, "%Y-%m-%dT%H:%M:%S", &t);
    if (!end)
        return 0;
    int ms = 0;
    if (*end == '.') {
        end++;
        for (int place = 100; *end >= '0' && *end <= '9'; end++, place /= 10)
            ms += (*end - '0') * place;
    }
    return (*end == 'Z' || !strcmp(end, "+00:00")) ? timegm(&t) * 1000LL + ms : 0;
}
void modelName(char *out, id model) {
    NSString *name = [model isKindOfClass:NSString.class] ? model : nil;
    memset(out, 0, 80);
    if (!name.length || ![name getCString:out maxLength:80 encoding:NSUTF8StringEncoding])
        strlcpy(out, "Unknown", 80);
}

// Claude repeats a message across assistant blocks and sometimes across copied
// sessions. Store only a stable numeric key, never the message or request IDs.
static Count messageKey(NSString *message, NSString *request) {
    uint64_t key = 14695981039346656037ULL;
    for (NSString *field in @[ message, request ]) {
        const unsigned char *p = (const unsigned char *)field.UTF8String;
        do {
            key = (key ^ *p) * 1099511628211ULL;
        } while (*p++);
    }
    return (Count)key;
}
static void parseClaude(NSDictionary *j, NSMutableData *data) {
    if (![j[@"type"] isEqual:@"assistant"])
        return;
    NSDictionary *message = obj(j[@"message"]), *u = obj(message[@"usage"]);
    if (!u || [message[@"model"] isEqual:@"<synthetic>"])
        return;
    Event e = {.ms = timestamp(j[@"timestamp"]),
               .percent = -1,
               .shortPercent = -1,
               .t3 = [j[@"entrypoint"] isEqual:@"t3-code"]};
    modelName(e.model, message[@"model"]);
    if ([message[@"id"] isKindOfClass:NSString.class]) {
        NSString *request = [j[@"requestId"] isKindOfClass:NSString.class] ? j[@"requestId"] : @"";
        e.cumulative = messageKey(message[@"id"], request);
    }
    e.input = value(u[@"input_tokens"]) + value(u[@"cache_creation_input_tokens"]);
    e.cached = value(u[@"cache_read_input_tokens"]);
    e.output = value(u[@"output_tokens"]);
    e.total = e.input + e.cached + e.output;
    if (e.ms && e.total > 0)
        [data appendBytes:&e length:sizeof e];
}
static void parse(LogCursor *h, NSMutableData *data, char *line, size_t len, BOOL claude, BOOL limits) {
    if (!len)
        return;
    line[len] = 0;
    if (limits) {
        if (len < 8192 && strstr(line, "\"rate_limit_event\""))
            @autoreleasepool {
                parseLimit(line, len, data);
            }
        return;
    }
    if (!claude && !h->offset && strstr(line, "\"session_meta\"")) {
        // The metadata line can include large instructions. Only inspect the prefix.
        char *q = strstr(line, "\"originator\"");
        if (q && (q = strchr(q, ':'))) {
            ++q;
            q += strspn(q, " \t");
            h->t3 = !strncmp(q, "\"T3 Code\"", 9);
        }
        return;
    }
    if (len == (claude ? sizeof(liveBuffer.line) : 32768) - 1 ||
        (claude ? !strstr(line, "\"usage\"")
                : (!strstr(line, "\"turn_context\"") && !strstr(line, "\"token_count\""))))
        return;
    @autoreleasepool {
        NSDictionary *j = obj([NSJSONSerialization JSONObjectWithData:[NSData dataWithBytesNoCopy:line
                                                                                           length:len
                                                                                     freeWhenDone:NO]
                                                              options:0
                                                                error:nil]);
        if (claude) {
            parseClaude(j, data);
            return;
        }
        NSDictionary *p = obj(j[@"payload"]);
        if ([j[@"type"] isEqual:@"turn_context"]) {
            modelName(h->model, p[@"model"]);
            return;
        }
        if (![p[@"type"] isEqual:@"token_count"] || ![j[@"type"] isEqual:@"event_msg"])
            return;
        Event e = {.ms = timestamp(j[@"timestamp"]), .percent = -1, .shortPercent = -1, .t3 = (int)h->t3};
        if (!e.ms)
            return;
        NSDictionary *info = obj(p[@"info"]), *u = obj(info[@"last_token_usage"]);
        if ([p[@"model"] isKindOfClass:NSString.class])
            modelName(e.model, p[@"model"]);
        else
            strlcpy(e.model, h->model[0] ? h->model : "Unknown", sizeof e.model);
        e.cumulative = value(obj(info[@"total_token_usage"])[@"total_tokens"]);
        if (!e.cumulative || e.cumulative != h->previous) {
            e.total = value(u[@"total_tokens"]);
            e.cached = value(u[@"cached_input_tokens"]);
            e.input = value(u[@"input_tokens"]) - e.cached;
            e.output = value(u[@"output_tokens"]);
        }
        // Repeated quota samples often carry the same last_token_usage.
        if (e.cumulative)
            h->previous = e.cumulative;
        NSDictionary *limits = obj(p[@"rate_limits"]);
        if (!limits[@"limit_id"] || limits[@"limit_id"] == NSNull.null ||
            [limits[@"limit_id"] isEqual:@"codex"]) {
            for (NSString *key in @[ @"primary", @"secondary" ]) {
                NSDictionary *w = obj(limits[key]);
                if (value(w[@"window_minutes"]) == 300 &&
                    [w[@"used_percent"] isKindOfClass:NSNumber.class]) {
                    e.shortPercent = [w[@"used_percent"] doubleValue];
                    e.shortReset = value(w[@"resets_at"]);
                }
                if (value(w[@"window_minutes"]) == 10080 &&
                    [w[@"used_percent"] isKindOfClass:NSNumber.class]) {
                    e.percent = [w[@"used_percent"] doubleValue];
                    if ([w[@"resets_at"] isKindOfClass:NSNumber.class])
                        e.reset = [w[@"resets_at"] longLongValue];
                }
            }
        }
        if (e.total || e.percent >= 0 || e.shortPercent >= 0)
            [data appendBytes:&e length:sizeof e];
    }
}
LogCursor logIdentity(const struct stat *st) {
    return (LogCursor){.inode = (Count)st->st_ino,
                       .size = st->st_size,
                       .mtime = st->st_mtimespec.tv_sec * 1000000000LL + st->st_mtimespec.tv_nsec,
                       .birth = st->st_birthtimespec.tv_sec * 1000000000LL + st->st_birthtimespec.tv_nsec};
}
BOOL canResumeLog(LogCursor saved, LogCursor current) {
    return saved.inode == current.inode && saved.birth == current.birth && saved.size <= current.size &&
           saved.offset >= 0 && saved.offset <= saved.size &&
           (saved.size != current.size || saved.mtime == current.mtime);
}

// The historical reader owns a separate buffer so a long scan cannot block live updates.
BOOL readLog(int fd, LogCursor current, LogCursor *cursor, BOOL claude, BOOL limits, LogBuffer *buffer,
             NSMutableData *out, Count *readBytes, BOOL (^cancelled)(void), BOOL (^flush)(NSData *batch)) {
    Count pos = cursor->offset;
    size_t used = 0, maxLine = (claude ? sizeof buffer->line : 32768) - 1;
    while (pos < current.size) {
        if (cancelled && cancelled())
            break;
        ssize_t n = pread(fd, buffer->chunk, MIN((Count)sizeof buffer->chunk, current.size - pos), pos);
        if (n <= 0)
            break;
        *readBytes += n;
        char *s = buffer->chunk, *end = s + n;
        while (s < end) {
            char *nl = memchr(s, '\n', end - s);
            size_t take = MIN((size_t)((nl ? nl : end) - s), maxLine - used);
            memcpy(buffer->line + used, s, take);
            used += take;
            if (!nl)
                break;
            parse(cursor, out, buffer->line, used, claude, limits);
            // Resume on a record boundary, even if this write ended with a partial line.
            cursor->offset = pos + (nl - buffer->chunk) + 1;
            used = 0;
            s = nl + 1;
        }
        pos += n;
        if (flush && out.length >= 2048 * sizeof(Event)) {
            if (!flush(out))
                return NO;
            out.length = 0;
        }
    }
    if (pos != current.size)
        return NO;
    cursor->size = current.size;
    cursor->mtime = current.mtime;
    return YES;
}

// One cache per file. A move into archived_sessions preserves the inode.
static void scanFile(FTSENT *file, NSString *dir, NSMutableData *all, BOOL claude) {
    LogCursor current = logIdentity(file->fts_statp), h = {0};
    NSString *path = [dir stringByAppendingFormat:@"/%llu.bin", (unsigned long long)current.inode];
    NSMutableData *d = [NSMutableData dataWithContentsOfFile:path];
    if (d.length >= sizeof h && (d.length - sizeof h) % sizeof(Event) == 0)
        [d getBytes:&h length:sizeof h];
    if (!canResumeLog(h, current)) {
        h = (LogCursor){.inode = current.inode, .birth = current.birth};
        d = [NSMutableData dataWithLength:sizeof h];
    }
    if (h.size != current.size || h.mtime != current.mtime) {
        BOOL limits = claude && !strncmp(file->fts_name, "events.", 7) && strstr(file->fts_name, ".log");
        int fd = open(file->fts_path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0) {
            if (errno != ENOENT)
                errors++;
            return;
        }
        BOOL ok = readLog(fd, current, &h, claude, limits, &liveBuffer, d, &bytes, nil, nil);
        close(fd);
        if (!ok) {
            errors++;
            return;
        }
        memcpy(d.mutableBytes, &h, sizeof h);
        if (![d writeToFile:path atomically:YES])
            errors++;
    }
    files++;
    [all appendBytes:(char *)d.bytes + sizeof h length:d.length - sizeof h];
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
int visitLogs(Provider source, BOOL history, BOOL (^visit)(FTSENT *)) {
    int failures = 0;
    NSArray *folders =
        source == Claude && history ? @[ [claudeHome() stringByAppendingPathComponent:@"projects"] ]
        : source == Claude ? @[ [claudeHome() stringByAppendingPathComponent:@"projects"], providerLogs() ]
        : source == GeminiCLI ? @[ [geminiHome() stringByAppendingPathComponent:@"tmp"] ]
        : source == Gemini    ? @[]
                              : @[
                                    [codexHome() stringByAppendingPathComponent:@"sessions"],
                                    [codexHome() stringByAppendingPathComponent:@"archived_sessions"]
                                ];
    time_t cutoff = time(NULL) - 7 * 86400;
    for (NSString *folder in folders) {
        BOOL limits = source == Claude && [folder isEqual:providerLogs()];
        char *paths[] = {(char *)folder.fileSystemRepresentation, NULL};
        FTS *tree = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
        if (!tree) {
            failures++;
            continue;
        }
        FTSENT *f;
        while ((f = fts_read(tree))) {
            if ((f->fts_info == FTS_NS && f->fts_errno != ENOENT) || f->fts_info == FTS_DNR ||
                (f->fts_info == FTS_ERR && f->fts_errno != ENOENT))
                failures++;
            if (f->fts_info != FTS_F || (source == Claude && !history && f->fts_statp->st_mtime < cutoff))
                continue;
            BOOL jsonl = f->fts_namelen > 6 && !strcmp(f->fts_name + f->fts_namelen - 6, ".jsonl");
            BOOL gemini = source == GeminiCLI && !strncmp(f->fts_name, "session-", 8) &&
                          strstr(f->fts_path, "/chats/") &&
                          (jsonl || !strcmp(f->fts_name + f->fts_namelen - 5, ".json"));
            if (limits                ? (!strncmp(f->fts_name, "events.", 7) && strstr(f->fts_name, ".log"))
                : source == GeminiCLI ? gemini
                                      : jsonl)
                @autoreleasepool {
                    if (!visit(f)) {
                        fts_close(tree);
                        return failures;
                    }
                }
        }
        fts_close(tree);
    }
    return failures;
}

// Record only filesystem metadata. Writers can keep a log open without producing
// a new FSEvents notification for every append.
NSData *logSnapshot(Provider source) {
    NSMutableData *snapshot = [NSMutableData data];
    visitLogs(source, NO, ^BOOL(FTSENT *entry) {
        const struct stat *st = entry->fts_statp;
        uint64_t fields[] = {st->st_ino, st->st_size, st->st_mtimespec.tv_sec, st->st_mtimespec.tv_nsec};
        [snapshot appendBytes:fields length:sizeof fields];
        return YES;
    });
    struct stat st;
    if (stat(t3Path().fileSystemRepresentation, &st) == 0)
        [snapshot appendBytes:&st.st_mtimespec length:sizeof st.st_mtimespec];
    if (source == Codex) {
        for (NSString *name in
             @[ @"codex-reset-credits.json", @"codex-reset-labels.json", @"codex-reset-posts.json" ]) {
            if (stat([cachePath() stringByAppendingPathComponent:name].fileSystemRepresentation, &st) == 0)
                [snapshot appendBytes:&st.st_mtimespec length:sizeof st.st_mtimespec];
        }
    }
    if (source == Gemini) {
        struct stat cacheStat;
        NSString *file = [cachePath() stringByAppendingPathComponent:@"gemini-quota.json"];
        Count slot = stat(file.fileSystemRepresentation, &cacheStat) == 0
                         ? (time(NULL) - cacheStat.st_mtime) / 300
                         : time(NULL) / 300;
        [snapshot appendBytes:&slot length:sizeof slot];
        if (stat(geminiSnapshot().fileSystemRepresentation, &st) == 0)
            [snapshot appendBytes:&st.st_mtimespec length:sizeof st.st_mtimespec];
    }
    return snapshot;
}

static void addTokens(Hour *r, const Event *e) {
    r->total += e->total;
    r->input += e->input;
    r->cached += e->cached;
    r->output += e->output;
    if (e->t3)
        r->t3 += e->total;
}
// Measure token volume from the first observation of one integer threshold to the next.
// A stale concurrent sample below the high-water mark cannot open a second interval.
typedef struct {
    Count previous, start, total;
    double high;
} StepTracker;
static void observeStep(StepTracker *s, Event e, BOOL changed, NSMutableData *steps) {
    s->total += e.total;
    if (e.percent < 0 || e.percent > 100 || !isfinite(e.percent))
        return;
    if (!s->previous || changed || e.ms - s->previous > 1800000) {
        *s = (StepTracker){.previous = e.ms, .high = e.percent};
        return;
    }
    s->previous = e.ms;
    if (e.percent <= s->high)
        return;
    if (s->start && e.ms > s->start && s->total > 0 && e.percent == s->high + 1 &&
        floor(e.percent) == e.percent) {
        QuotaStep row = {.from = s->start, .to = e.ms, .total = s->total, .used = (int)e.percent};
        [steps appendBytes:&row length:sizeof row];
    }
    s->start = e.ms;
    s->total = 0;
    s->high = e.percent;
}
// Collapse events sharing a millisecond before assigning the right-closed interval (start, end].
// Raw hourly totals remain available even for tokens outside a comparable interval.
typedef struct {
    Event previous, batch;
    Count prefix, prefixCached, prefixOutput;
    BOOL conflict, broken;
    Count firstPending;
    StepTracker tracker;
} Alignment;

static void closeBatch(Alignment *state, Hour *r, NSMutableData *steps) {
    Event e = state->batch, prev = state->previous;
    BOOL changed = prev.ms && e.reset && prev.reset && llabs(e.reset - prev.reset) > 90;
    BOOL scheduled = changed && prev.reset >= prev.ms / 1000 && prev.reset <= e.ms / 1000;
    BOOL bad = state->conflict;
    if (bad)
        r->flags |= Conflict;
    if (steps) {
        if (bad || state->broken || (e.percent >= 0 && (!e.reset || e.reset <= e.ms / 1000)))
            state->tracker = (StepTracker){0};
        else
            observeStep(&state->tracker, e, changed, steps);
    }
    if (e.percent < 0) {
        if (e.total > 0 && !state->firstPending)
            state->firstPending = e.ms;
        return;
    }
    BOOL gap = !prev.ms || e.ms - prev.ms > 1800000;
    BOOL newHour = r->first < 0;
    if (newHour) {
        BOOL fresh = gap || state->broken ||
                     (state->firstPending && state->firstPending / 3600000 < r->hour) || changed;
        if (fresh) {
            r->flags |= Partial | Single;
            if (prev.ms)
                r->flags |= Interrupted;
            state->prefix = r->total;
            state->prefixCached = r->cached;
            state->prefixOutput = r->output;
        } else {
            state->prefix = state->prefixCached = state->prefixOutput = 0;
        }
        r->first = fresh ? e.percent : prev.percent;
        r->startMS = fresh ? e.ms : prev.ms;
    } else {
        r->flags &= ~Single;
        if (gap)
            r->flags |= Gap;
    }
    if (changed) {
        if (scheduled || e.percent < prev.percent) {
            if (r->boundary)
                r->flags |= Conflict;
            r->boundary = scheduled ? prev.reset : e.ms / 1000;
            r->estimated = !scheduled;
            r->priorDeadline = prev.reset;
            r->priorSeen = prev.ms / 1000;
            r->nextDeadline = e.reset;
            r->origin = scheduled ? OriginScheduled : OriginUnknown;
        }
        if (!(newHour && scheduled && prev.reset <= r->hour * 3600))
            r->flags |= Reset;
    }
    if (e.percent < r->last || e.percent < r->first)
        r->flags |= Reversal;
    if (!e.reset || e.reset <= e.ms / 1000)
        r->flags |= Deadline;
    r->last = e.percent;
    r->endMS = e.ms;
    r->seen = e.ms / 1000;
    r->reset = e.reset;
    r->prefix = state->prefix;
    r->unpaired = state->prefix;
    r->unpairedCached = state->prefixCached;
    r->unpairedOutput = state->prefixOutput;
    state->previous = e;
    state->firstPending = 0;
    state->broken = bad || !e.reset || e.reset <= e.ms / 1000;
}
Reports *scan(Provider source, BOOL five, ScanStats *stats, NSData **steps) {
    Alignment state = {0};
    NSMutableData *measurements = steps ? [NSMutableData data] : nil;
    *stats = (ScanStats){0};
    BOOL claude = source == Claude;
    NSString *dir = [cachePath() stringByAppendingPathComponent:providerName(source)];
    errors = files = 0;
    bytes = 0;
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    NSMutableData *all = [NSMutableData data];
    int failures = visitLogs(source, NO, ^BOOL(FTSENT *file) {
        if (source == GeminiCLI)
            appendGeminiFile([NSString stringWithUTF8String:file->fts_path], all, stats);
        else
            scanFile(file, dir, all, claude);
        return YES;
    });
    errors += failures;
    if (source == Gemini)
        importGemini(all, stats, YES);
    Event *events = all.mutableBytes;
    size_t count = all.length / sizeof(Event);
    if (count)
        qsort(events, count, sizeof(Event), compare);
    NSMutableData *rows = [NSMutableData data];
    // Quota is account-wide. Merge concurrent sessions before calculating changes.
    NSMutableDictionary<NSString *, NSMutableData *> *models = [NSMutableDictionary dictionary];
    NSMutableSet *seen = claude ? [NSMutableSet set] : nil;
    Count cutoff = time(NULL) / 3600 - 167;

    Hour *r = NULL;
    for (size_t i = 0; i < count; i++) {
        Event e = events[i];
        if (claude) {
            if (e.ms / 3600000 < cutoff)
                continue;
            if (e.cumulative) {
                if ([seen containsObject:@(e.cumulative)])
                    continue;
                [seen addObject:@(e.cumulative)];
            }
        } else if (i && e.ms == events[i - 1].ms && e.cumulative &&
                   e.cumulative == events[i - 1].cumulative &&
                   !strncmp(e.model, events[i - 1].model, sizeof e.model))
            continue;
        if (e.percent >= 0 && e.percent <= 100)
            stats->weekly = (Reading){e.ms / 1000, e.reset, e.percent};
        if (e.shortPercent >= 0 && e.shortPercent <= 100)
            stats->shortTerm = (Reading){e.ms / 1000, e.shortReset, e.shortPercent};
        if (five) {
            e.percent = e.shortPercent;
            e.reset = e.shortReset;
        }
        if (!e.total && e.percent < 0)
            continue;
        if (state.batch.ms != e.ms) {
            if (state.batch.ms)
                closeBatch(&state, r, measurements);
            state.batch = (Event){.ms = e.ms, .percent = -1};
            state.conflict = NO;
        }
        if (e.percent > 100 || !isfinite(e.percent)) {
            state.conflict = YES;
            e.percent = -1;
        }
        if (e.percent >= 0) {
            if (state.batch.percent >= 0 &&
                (state.batch.percent != e.percent || llabs(state.batch.reset - e.reset) > 90))
                state.conflict = YES;
            // Deterministic even if the log enumeration order changes.
            if (state.batch.percent < e.percent ||
                (state.batch.percent == e.percent && state.batch.reset < e.reset)) {
                state.batch.percent = e.percent;
                state.batch.reset = e.reset;
            }
        }
        state.batch.total += e.total;
        Count hour = e.ms / 3600000;
        if (!r || hour != r->hour) {
            Hour next = {.hour = hour, .first = -1, .last = -1};
            [rows appendBytes:&next length:sizeof next];
            r = (Hour *)((char *)rows.mutableBytes + rows.length - sizeof next);
        }
        addTokens(r, &e);
        r->unpaired += e.total;
        r->unpairedCached += e.cached;
        r->unpairedOutput += e.output;
        if (e.total < 0 || e.cached < 0 || e.input < 0 || e.output < 0 ||
            e.cached + e.input + e.output != e.total) {
            r->flags |= InvalidTokens;
            state.conflict = YES;
        }
        if (e.total > 0)
            @autoreleasepool {
                NSString *model = [[NSString alloc] initWithBytes:e.model
                                                           length:strnlen(e.model, sizeof e.model)
                                                         encoding:NSUTF8StringEncoding]
                                      ?: @"Unknown";
                NSMutableData *d = models[model];
                if (!d)
                    models[model] = d = [NSMutableData data];
                Hour *last = d.length ? ((Hour *)d.mutableBytes) + d.length / sizeof(Hour) - 1 : NULL;
                if (!last || last->hour != hour) {
                    Hour next = {.hour = hour, .first = -1, .last = -1};
                    [d appendBytes:&next length:sizeof next];
                    last = ((Hour *)d.mutableBytes) + d.length / sizeof(Hour) - 1;
                }
                addTokens(last, &e);
            }
    }
    if (state.batch.ms)
        closeBatch(&state, r, measurements);
    stats->files += files;
    stats->errors += errors;
    stats->bytes += bytes;
    if (source == Codex)
        applyCodexOrigins(rows, five, stats);
    // The quota belongs to the account. Never assign a shared hour to one model.
    const Hour *aggregate = rows.bytes;
    for (NSMutableData *d in models.allValues) {
        Hour *part = d.mutableBytes;
        NSUInteger j = 0;
        for (NSUInteger i = 0; i < d.length / sizeof(Hour); i++) {
            while (aggregate[j].hour < part[i].hour)
                j++;
            if (aggregate[j].total == part[i].total)
                part[i] = aggregate[j];
            else
                part[i].flags = Mixed;
        }
    }
    if (steps)
        *steps = measurements;
    models[@""] = rows;
    return [models copy];
}
BOOL valid(Hour r) {
    return r.first >= 0 && r.first < 100 && r.last >= r.first && r.last <= 100 &&
           !(r.flags & (Gap | Reset | Mixed | Single | Conflict | Deadline | InvalidTokens));
}
Count matched(Hour r) {
    return valid(r) && r.total > r.unpaired ? r.total - r.unpaired : 0;
}
double perPoint(Hour r) {
    return matched(r) && r.last > r.first ? matched(r) / (r.last - r.first) : NAN;
}
Pool poolHours(NSData *data, Count start, Count end) {
    Pool pool = {0};
    const Hour *rows = data.bytes;
    for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++) {
        Hour r = rows[i];
        if (r.hour < start || r.hour >= end || !matched(r))
            continue;
        if (!r.startMS || r.startMS != pool.endMS)
            pool.runs++;
        pool.endMS = r.endMS;
        pool.tokens += matched(r);
        pool.points += r.last - r.first;
        pool.hours++;
    }
    return pool;
}
// Conditional envelope for the same included observations under +/-0.5 pp per reading.
// Shared endpoints cancel within contiguous runs. No sampling distribution is assumed.
Range roundingScenario(Pool a, Pool b) {
    if (!a.tokens || !b.tokens || a.points <= 0 || b.points <= 0)
        return (Range){NAN, NAN};
    // Eliminate floating-point noise when the nominal lower denominator is zero.
    if (fabs(a.points - a.runs) < 1e-9)
        a.points = a.runs;
    if (fabs(b.points - b.runs) < 1e-9)
        b.points = b.runs;
    double scale = (double)a.tokens / b.tokens;
    double low = scale * fmax(0, b.points - b.runs) / (a.points + a.runs);
    double high = a.points > a.runs ? scale * (b.points + b.runs) / (a.points - a.runs) : INFINITY;
    return (Range){100 * (low - 1), 100 * (high - 1)};
}
double pooledRate(Pool pool) {
    return pool.points > 0 ? pool.tokens / pool.points : NAN;
}
double rollingRate(const Hour *rows, NSUInteger i) {
    if (i < 2)
        return NAN;
    double points = 0, tokens = 0;
    for (NSUInteger j = i - 2; j <= i; j++) {
        Hour r = rows[j];
        if (j > i - 2 && (r.boundary || (r.flags & Interrupted)))
            return NAN;
        if (r.hour != rows[i].hour - (Count)(i - j) || !matched(r))
            return NAN;
        points += r.last - r.first;
        tokens += matched(r);
    }
    return points > 0 ? tokens / points : NAN;
}
NSString *stamp(Count seconds, NSString *format) {
    static NSDateFormatter *df;
    if (!df) {
        df = [NSDateFormatter new];
        df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        df.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:32400];
    }
    df.dateFormat = format;
    return [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:seconds]];
}
NSString *csv(NSData *data, BOOL five) {
    NSMutableString *s =
        [@"KST,total,cached,uncached_input,output,T3,weekly_start,weekly_end,change_pp,pp_"
         @"per_million,flags,tokens_per_pp,tokens_per_pp_3h,matched_tokens,matched_cached,matched_output,"
         @"start_ms,end_ms,boundary_s,flags_mask,hour_utc,unpaired,prefix\n" mutableCopy];
    if (five)
        [s replaceOccurrencesOfString:@"weekly_"
                           withString:@"five_hour_"
                              options:0
                                range:NSMakeRange(0, s.length)];
    const Hour *a = data.bytes;
    for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++) {
        Hour r = a[i];
        [s appendFormat:@"%@,%lld,%lld,%lld,%lld,%lld,", stamp(r.hour * 3600, @"yyyy-MM-dd HH:mm"), r.total,
                        r.cached, r.input, r.output, r.t3];
        if (r.first >= 0)
            [s appendFormat:@"%.10g,%.10g", r.first, r.last];
        else
            [s appendString:@","];
        [s appendString:@","];
        if (valid(r))
            [s appendFormat:@"%.10g", r.last - r.first];
        [s appendString:@","];
        if (matched(r))
            [s appendFormat:@"%.5f", (r.last - r.first) * 1e6 / matched(r)];
        [s appendFormat:@",%@%@%@%@%@%@%@%@%@%@,", r.flags & Partial ? @"partial " : @"",
                        r.flags & Gap ? @"gap " : @"", r.flags & Reset ? @"reset " : @"",
                        r.flags & Reversal ? @"reversal " : @"", r.flags & Mixed ? @"mixed " : @"",
                        r.flags & Single ? @"single " : @"", r.flags & Conflict ? @"conflict " : @"",
                        r.flags & Deadline ? @"deadline " : @"",
                        r.flags & InvalidTokens ? @"invalid " : @"",
                        r.flags & Interrupted ? @"interrupted" : @""];
        // Flags are also exported numerically for independent reconstruction.
        double rate = perPoint(r), rolling = rollingRate(a, i);
        if (isfinite(rate))
            [s appendFormat:@"%lld", llround(rate)];
        [s appendString:@","];
        if (isfinite(rolling))
            [s appendFormat:@"%lld", llround(rolling)];
        Count amount = matched(r);
        [s appendFormat:@",%lld,%lld,%lld,%lld,%lld,%lld,%d,%lld,%lld,%lld\n", amount,
                        amount ? r.cached - r.unpairedCached : 0, amount ? r.output - r.unpairedOutput : 0,
                        r.startMS, r.endMS, r.boundary, r.flags, r.hour, r.unpaired, r.prefix];
    }
    return s;
}
NSString *claudeHome(void) {
    return NSProcessInfo.processInfo.environment[@"CLAUDE_CONFIG_DIR"]
               ?: [NSHomeDirectory() stringByAppendingString:@"/.claude"];
}
NSString *codexHome(void) {
    return NSProcessInfo.processInfo.environment[@"CODEX_HOME"]
               ?: [NSHomeDirectory() stringByAppendingString:@"/.codex"];
}
NSString *detectorSetting(NSString *key) {
    // Earlier source builds may have opted out of provider or announcement requests.
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    return env[[@"TBD_" stringByAppendingString:key]] ?: env[[@"TUSD_" stringByAppendingString:key]];
}
static BOOL realDirectory(NSString *path) {
    struct stat info;
    return lstat(path.fileSystemRepresentation, &info) == 0 && S_ISDIR(info.st_mode);
}

NSString *defaultCachePath(NSString *caches) {
    NSString *old = [caches stringByAppendingPathComponent:@"io.github.token-usage-shitting-detector"];
    NSString *root = [caches stringByAppendingPathComponent:@"io.github.token-bullshit-detector"];
    NSString *legacy = [old stringByAppendingPathComponent:@"v3"];
    NSString *current = [root stringByAppendingPathComponent:@"v3"];
    if (realDirectory(current) || !realDirectory(old) || !realDirectory(legacy))
        return current;
    // A single exclusive rename preserves permissions, annotations and snapshots.
    // Never replace a new cache when the app and CLI start simultaneously.
    BOOL existing = realDirectory(root);
    if (renamex_np((existing ? legacy : old).fileSystemRepresentation,
                   (existing ? current : root).fileSystemRepresentation, RENAME_EXCL) == 0)
        return current;
    if (realDirectory(current) || !realDirectory(legacy))
        return current;
    // If the move was denied, continue using the original evidence in place.
    return legacy;
}

NSString *cachePath(void) {
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        path =
            detectorSetting(@"CACHE")
                ?: defaultCachePath([NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches"]);
    });
    return path;
}
