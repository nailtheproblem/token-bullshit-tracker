#import "Usage.h"
#include <fcntl.h>
#include <fts.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#import "CodexResets.h"
#import "Providers.h"
typedef struct {
    Count inode, offset, mtime, size, previous, t3, birth;
    char model[80];
} Header;
static int errors, files;
static Count bytes;
static char buffer[524288], line[1024 * 1024];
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
static void parse(Header *h, NSMutableData *data, size_t len, BOOL claude, BOOL limits) {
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
    if (len == (claude ? sizeof(line) : 32768) - 1 ||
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
// One cache per file. A move into archived_sessions preserves the inode.
static void scanFile(FTSENT *file, NSString *dir, NSMutableData *all, BOOL claude) {
    struct stat *st = file->fts_statp;
    BOOL limits = claude && !strncmp(file->fts_name, "events.", 7) && strstr(file->fts_name, ".log");
    Count mtime = st->st_mtimespec.tv_sec * 1000000000LL + st->st_mtimespec.tv_nsec;
    NSString *path = [dir stringByAppendingFormat:@"/%llu.bin", (unsigned long long)st->st_ino];
    NSMutableData *d = [NSMutableData dataWithContentsOfFile:path];
    Header h = {0};
    if (d.length >= sizeof h && (d.length - sizeof h) % sizeof(Event) == 0)
        [d getBytes:&h length:sizeof h];
    Count birth = st->st_birthtimespec.tv_sec * 1000000000LL + st->st_birthtimespec.tv_nsec;
    if (h.birth != birth || h.inode != (Count)st->st_ino || h.size > st->st_size || h.offset < 0 ||
        h.offset > h.size || (h.size == st->st_size && h.mtime != mtime)) {
        h = (Header){.inode = st->st_ino, .birth = birth};
        d = [NSMutableData dataWithLength:sizeof h];
    }
    if (h.size != st->st_size || h.mtime != mtime) {
        int fd = open(file->fts_path, O_RDONLY | O_NOFOLLOW);
        if (fd < 0) {
            errors++;
            return;
        }
        Count pos = h.offset;
        size_t used = 0;
        while (pos < st->st_size) {
            ssize_t n = pread(fd, buffer, MIN((Count)sizeof buffer, st->st_size - pos), pos);
            if (n <= 0) {
                errors++;
                break;
            }
            bytes += n;
            char *s = buffer, *end = buffer + n;
            while (s < end) {
                char *nl = memchr(s, '\n', end - s);
                size_t take = MIN((size_t)((nl ? nl : end) - s), (claude ? sizeof line : 32768) - 1 - used);
                memcpy(line + used, s, take);
                used += take;
                if (!nl)
                    break;
                parse(&h, d, used, claude, limits);
                // Advance the cache cursor only after a complete JSONL record.
                h.offset = pos + (nl - buffer) + 1;
                used = 0;
                s = nl + 1;
            }
            pos += n;
        }
        close(fd);
        if (pos == st->st_size) {
            h.size = pos;
            h.mtime = mtime;
            memcpy(d.mutableBytes, &h, sizeof h);
            if (![d writeToFile:path atomically:YES])
                errors++;
        }
    }
    [all appendBytes:(char *)d.bytes + sizeof h length:d.length - sizeof h];
    files++;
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
static int visitLogs(Provider source, void (^visit)(FTSENT *)) {
    int failures = 0;
    NSArray *folders =
        source == Claude ? @[ [claudeHome() stringByAppendingPathComponent:@"projects"], providerLogs() ]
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
            if (f->fts_info != FTS_F || (source == Claude && f->fts_statp->st_mtime < cutoff))
                continue;
            BOOL jsonl = f->fts_namelen > 6 && !strcmp(f->fts_name + f->fts_namelen - 6, ".jsonl");
            BOOL gemini = source == GeminiCLI && !strncmp(f->fts_name, "session-", 8) &&
                          strstr(f->fts_path, "/chats/") &&
                          (jsonl || !strcmp(f->fts_name + f->fts_namelen - 5, ".json"));
            if (limits                ? (!strncmp(f->fts_name, "events.", 7) && strstr(f->fts_name, ".log"))
                : source == GeminiCLI ? gemini
                                      : jsonl)
                @autoreleasepool {
                    visit(f);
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
    visitLogs(source, ^(FTSENT *entry) {
        const struct stat *st = entry->fts_statp;
        uint64_t fields[] = {st->st_ino, st->st_size, st->st_mtimespec.tv_sec, st->st_mtimespec.tv_nsec};
        [snapshot appendBytes:fields length:sizeof fields];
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
Reports *scan(Provider source, BOOL five, ScanStats *stats, NSData **steps) {
    StepTracker tracker = {0};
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
    int failures = visitLogs(source, ^(FTSENT *file) {
        if (source == GeminiCLI)
            appendGeminiFile([NSString stringWithUTF8String:file->fts_path], all, stats);
        else
            scanFile(file, dir, all, claude);
    });
    errors += failures;
    if (source == Gemini)
        importGemini(source, all, stats);
    Event *events = all.mutableBytes;
    size_t count = all.length / sizeof(Event);
    if (count)
        qsort(events, count, sizeof(Event), compare);
    NSMutableData *rows = [NSMutableData data];
    // Quota is account-wide. Merge concurrent sessions before calculating changes.
    NSMutableDictionary<NSString *, NSMutableData *> *models = [NSMutableDictionary dictionary];
    NSMutableSet *seen = claude ? [NSMutableSet set] : nil;
    Count cutoff = time(NULL) / 3600 - 167;
    Event prev = {0};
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
        if (e.percent >= 0)
            stats->weekly = (Reading){e.ms / 1000, e.reset, e.percent};
        if (e.shortPercent >= 0)
            stats->shortTerm = (Reading){e.ms / 1000, e.shortReset, e.shortPercent};
        if (five) {
            e.percent = e.shortPercent;
            e.reset = e.shortReset;
        }
        if (!e.total && e.percent < 0)
            continue;
        BOOL changed = prev.ms && e.reset && prev.reset && llabs(e.reset - prev.reset) > 90;
        if (steps)
            observeStep(&tracker, e, changed, measurements);
        Count hour = e.ms / 3600000;
        if (!r || hour != r->hour) {
            Hour next = {.hour = hour, .first = -1, .last = -1};
            [rows appendBytes:&next length:sizeof next];
            r = (Hour *)((char *)rows.mutableBytes + rows.length - sizeof next);
        }
        addTokens(r, &e);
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
        if (e.percent < 0)
            continue;
        BOOL gap = !prev.ms || e.ms - prev.ms > 1800000;
        BOOL newHour = r->first < 0;
        if (!newHour && e.ms != prev.ms)
            r->flags &= ~Single;
        if (newHour && gap && prev.ms && e.percent != prev.percent)
            r->flags |= Interrupted;
        if (r->first < 0) {
            r->first = gap ? e.percent : prev.percent;
            if (gap)
                r->flags |= Partial | Single;
        }
        if (changed) {
            BOOL scheduled = prev.reset >= prev.ms / 1000 && prev.reset <= e.ms / 1000;
            if (scheduled || e.percent < prev.percent) {
                r->boundary = scheduled ? prev.reset : e.ms / 1000;
                r->estimated = !scheduled;
                r->priorDeadline = prev.reset;
                r->priorSeen = prev.ms / 1000;
                r->nextDeadline = e.reset;
                r->origin = scheduled ? OriginScheduled : OriginUnknown;
            }
            // A reset well before this hour does not invalidate subsequent
            // within-hour changes. The first fresh reading becomes the baseline.
            if (newHour && scheduled && prev.reset <= hour * 3600) {
                r->flags |= Partial | Single;
                r->first = e.percent;
            } else
                r->flags |= Reset;
        } else if (gap && !newHour && prev.ms && e.percent != prev.percent)
            r->flags |= Gap;
        else if (!gap && prev.ms && e.percent < prev.percent)
            r->flags |= Reversal;
        r->last = e.percent;
        r->seen = e.ms / 1000;
        r->reset = e.reset;
        prev = e;
    }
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
    return r.first >= 0 && r.last >= r.first && !(r.flags & (Gap | Reset | Mixed | Single));
}
double perPoint(Hour r) {
    return valid(r) && r.total > 0 && r.last > r.first ? r.total / (r.last - r.first) : NAN;
}
Pool poolHours(NSData *data, Count start, Count end) {
    Pool pool = {0};
    const Hour *rows = data.bytes;
    for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++) {
        Hour r = rows[i];
        if (r.hour < start || r.hour >= end || !valid(r) || r.total <= 0)
            continue;
        pool.tokens += r.total;
        pool.points += r.last - r.first;
        pool.hours++;
    }
    return pool;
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
        if (r.hour != rows[i].hour - (Count)(i - j) || !valid(r) || r.total <= 0)
            return NAN;
        points += r.last - r.first;
        tokens += r.total;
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
    NSMutableString *s = [@"KST,total,cached,uncached_input,output,T3,weekly_start,weekly_end,change_pp,pp_"
                          @"per_million,flags,tokens_per_pp,tokens_per_pp_3h\n" mutableCopy];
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
            [s appendFormat:@"%g,%g", r.first, r.last];
        else
            [s appendString:@","];
        [s appendString:@","];
        if (valid(r))
            [s appendFormat:@"%g", r.last - r.first];
        [s appendString:@","];
        if (valid(r) && r.total)
            [s appendFormat:@"%.5f", (r.last - r.first) * 1e6 / r.total];
        [s appendFormat:@",%@%@%@%@%@%@,", r.flags & Partial ? @"partial " : @"",
                        r.flags & Gap ? @"gap " : @"", r.flags & Reset ? @"reset " : @"",
                        r.flags & Reversal ? @"reversal" : @"", r.flags & Mixed ? @"mixed" : @"",
                        r.flags & Single ? @"single" : @""];
        double rate = perPoint(r), rolling = rollingRate(a, i);
        if (isfinite(rate))
            [s appendFormat:@"%lld", llround(rate)];
        [s appendString:@","];
        if (isfinite(rolling))
            [s appendFormat:@"%lld", llround(rolling)];
        [s appendString:@"\n"];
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
NSString *cachePath(void) {
    return NSProcessInfo.processInfo.environment[@"TUSD_CACHE"]
               ?: [NSHomeDirectory() stringByAppendingString:
                                         @"/Library/Caches/io.github.token-usage-shitting-detector/v3"];
}
