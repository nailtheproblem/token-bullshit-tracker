#import "Usage.h"
#include <fcntl.h>
#include <fts.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

typedef struct {
    Count ms, cumulative, total, cached, input, output, reset;
    double percent;
    int t3;
} Event;
typedef struct {
    Count inode, offset, mtime, size, previous, t3, birth;
} Header;
static int errors, files;
static Count bytes;
static char buffer[524288], line[32768];
static id obj(id x) {
    return [x isKindOfClass:NSDictionary.class] ? x : nil;
}
static Count value(id x) {
    return [x isKindOfClass:NSNumber.class] ? [x longLongValue] : 0;
}
static Count timestamp(NSString *str) {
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
static void parse(Header *h, NSMutableData *data, size_t len) {
    if (!len)
        return;
    line[len] = 0;
    if (!h->offset && strstr(line, "\"session_meta\"")) {
        // The metadata line can include large instructions. Only inspect the prefix.
        char *q = strstr(line, "\"originator\"");
        if (q && (q = strchr(q, ':'))) {
            ++q;
            q += strspn(q, " \t");
            h->t3 = !strncmp(q, "\"T3 Code\"", 9);
        }
        return;
    }
    if (len == sizeof(line) - 1 || !strstr(line, "\"token_count\""))
        return;
    @autoreleasepool {
        NSDictionary *j = obj([NSJSONSerialization JSONObjectWithData:[NSData dataWithBytesNoCopy:line
                                                                                           length:len
                                                                                     freeWhenDone:NO]
                                                              options:0
                                                                error:nil]);
        NSDictionary *p = obj(j[@"payload"]);
        if (![p[@"type"] isEqual:@"token_count"] || ![j[@"type"] isEqual:@"event_msg"])
            return;
        Event e = {.ms = timestamp(j[@"timestamp"]), .percent = -1, .t3 = (int)h->t3};
        if (!e.ms)
            return;
        NSDictionary *info = obj(p[@"info"]), *u = obj(info[@"last_token_usage"]);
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
                if (value(w[@"window_minutes"]) == 10080 &&
                    [w[@"used_percent"] isKindOfClass:NSNumber.class]) {
                    e.percent = [w[@"used_percent"] doubleValue];
                    if ([w[@"resets_at"] isKindOfClass:NSNumber.class])
                        e.reset = [w[@"resets_at"] longLongValue];
                    break;
                }
            }
        }
        if (e.total || e.percent >= 0)
            [data appendBytes:&e length:sizeof e];
    }
}
// One cache per file. A move into archived_sessions preserves the inode.
static void scanFile(FTSENT *file, NSString *dir, NSMutableData *all) {
    struct stat *st = file->fts_statp;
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
                size_t take = MIN((size_t)((nl ? nl : end) - s), sizeof(line) - 1 - used);
                memcpy(line + used, s, take);
                used += take;
                if (!nl)
                    break;
                parse(&h, d, used);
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
    return x->total > y->total ? -1 : x->total < y->total;
}
static int visitLogs(NSString *root, void (^visit)(FTSENT *)) {
    int failures = 0;
    for (NSString *name in @[ @"sessions", @"archived_sessions" ]) {
        NSString *folder = [root stringByAppendingPathComponent:name];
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
            if (f->fts_info == FTS_F && f->fts_namelen > 6 &&
                !strcmp(f->fts_name + f->fts_namelen - 6, ".jsonl"))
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
NSData *logSnapshot(void) {
    NSMutableData *snapshot = [NSMutableData data];
    visitLogs(codexHome(), ^(FTSENT *entry) {
        const struct stat *st = entry->fts_statp;
        uint64_t fields[] = {st->st_ino, st->st_size, st->st_mtimespec.tv_sec, st->st_mtimespec.tv_nsec};
        [snapshot appendBytes:fields length:sizeof fields];
    });
    return snapshot;
}

NSData *scan(NSString *root, NSString *dir, ScanStats *stats) {
    errors = files = 0;
    bytes = 0;
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    NSMutableData *all = [NSMutableData data];
    int failures = visitLogs(root, ^(FTSENT *file) {
        scanFile(file, dir, all);
    });
    errors += failures;
    Event *events = all.mutableBytes;
    size_t count = all.length / sizeof(Event);
    if (count)
        qsort(events, count, sizeof(Event), compare);
    NSMutableData *rows = [NSMutableData data];
    // Quota is account-wide. Merge concurrent sessions before calculating changes.
    Event prev = {0};
    Hour *r = NULL;
    for (size_t i = 0; i < count; i++) {
        Event e = events[i];
        if (i && e.ms == events[i - 1].ms && e.cumulative && e.cumulative == events[i - 1].cumulative)
            continue;
        Count hour = e.ms / 3600000;
        if (!r || hour != r->hour) {
            Hour next = {.hour = hour, .first = -1, .last = -1};
            [rows appendBytes:&next length:sizeof next];
            r = (Hour *)((char *)rows.mutableBytes + rows.length - sizeof next);
        }
        r->total += e.total;
        r->input += e.input;
        r->cached += e.cached;
        r->output += e.output;
        if (e.t3)
            r->t3 += e.total;
        if (e.percent < 0)
            continue;
        BOOL gap = !prev.ms || e.ms - prev.ms > 1800000;
        if (r->first < 0) {
            r->first = gap ? e.percent : prev.percent;
            if (gap)
                r->flags |= Partial;
        }
        if (prev.ms && e.reset && prev.reset && llabs(e.reset - prev.reset) > 90)
            r->flags |= Reset;
        else if (gap && prev.ms && e.percent != prev.percent)
            r->flags |= Gap;
        else if (prev.ms && e.percent < prev.percent)
            r->flags |= Reversal;
        r->last = e.percent;
        r->seen = e.ms / 1000;
        r->reset = e.reset;
        prev = e;
    }
    *stats = (ScanStats){files, errors, bytes};
    return rows;
}
BOOL valid(Hour r) {
    return r.first >= 0 && r.last >= r.first && !(r.flags & (Gap | Reset));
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
NSString *csv(NSData *data) {
    NSMutableString *s = [@"KST,total,cached,uncached_input,output,T3,weekly_start,weekly_end,change_pp,pp_"
                          @"per_million,flags\n" mutableCopy];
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
        [s appendFormat:@",%@%@%@%@\n", r.flags & Partial ? @"partial " : @"",
                        r.flags & Gap ? @"gap " : @"", r.flags & Reset ? @"reset " : @"",
                        r.flags & Reversal ? @"reversal" : @""];
    }
    return s;
}
NSString *codexHome(void) {
    return NSProcessInfo.processInfo.environment[@"CODEX_HOME"]
               ?: [NSHomeDirectory() stringByAppendingString:@"/.codex"];
}
NSString *cachePath(void) {
    return NSProcessInfo.processInfo.environment[@"TUSD_CACHE"]
               ?: [NSHomeDirectory() stringByAppendingString:
                                         @"/Library/Caches/io.github.token-usage-shitting-detector/v1"];
}
