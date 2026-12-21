#import "Providers.h"
#include <signal.h>
#include <sys/stat.h>

NSString *providerName(Provider p) {
    return @[ @"Codex", @"Claude", @"Gemini", @"Gemini CLI" ][p];
}
static NSString *setting(NSString *name, NSString *path) {
    return trackerSetting(name) ?: [NSHomeDirectory() stringByAppendingPathComponent:path];
}
NSString *providerLogs(void) {
    return setting(@"PROVIDER_LOGS", @".t3/userdata/logs/provider");
}
NSString *geminiHome(void) {
    return setting(@"GEMINI_HOME", @".gemini");
}
NSString *geminiSnapshot(void) {
    return setting(@"GEMINI_CACHE", @".t3/userdata/usage-antigravity-cache-v1.json");
}
static NSDictionary *dict(id obj) {
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}
static NSArray *array(id obj) {
    return [obj isKindOfClass:NSArray.class] ? obj : nil;
}
static NSNumber *num(id obj) {
    return [obj isKindOfClass:NSNumber.class] ? obj : nil;
}
static NSString *str(id obj) {
    return [obj isKindOfClass:NSString.class] ? obj : nil;
}
static id json(NSData *d) {
    return d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
}
static double percent(id value, BOOL remaining) {
    if (!num(value) || [value doubleValue] < 0 || [value doubleValue] > 1)
        return -1;
    double fraction = [value doubleValue];
    return round((remaining ? 1 - fraction : fraction) * 1e6) / 1e4;
}

// Parse only decoded SDK notifications, never matches embedded in prompts or tool output.
void parseLimit(const char *line, size_t len, NSMutableData *events) {
    const char *start = memchr(line, '{', len);
    if (!start)
        return;
    NSDictionary *d = dict(json([NSData dataWithBytes:start length:len - (start - line)]));
    if (![d[@"provider"] isEqual:@"claudeAgent"])
        return;
    NSDictionary *event = dict(d[@"event"]), *p = dict(event[@"payload"]);
    if (![event[@"direction"] isEqual:@"incoming"] || ![p[@"type"] isEqual:@"rate_limit_event"])
        return;
    NSDictionary *windows = dict(dict(p[@"rate_limit_info"])[@"unifiedWindows"]);
    NSDictionary *weekly = dict(windows[@"seven_day"]), *shortTerm = dict(windows[@"five_hour"]);
    Event e = {.ms = timestamp(p[@"written_at"]),
               .percent = percent(weekly[@"utilization"], NO),
               .shortPercent = percent(shortTerm[@"utilization"], NO),
               .reset = num(weekly[@"resetsAt"]).longLongValue,
               .shortReset = num(shortTerm[@"resetsAt"]).longLongValue};
    if (!e.ms && line[0] == '[' && strchr(line, ']'))
        e.ms = timestamp([[NSString alloc] initWithBytes:line + 1
                                                  length:strchr(line, ']') - line - 1
                                                encoding:NSUTF8StringEncoding]);
    if (e.ms && (e.percent >= 0 || e.shortPercent >= 0))
        [events appendBytes:&e length:sizeof e];
}

// Only the installed Antigravity CLI handles sign-in. No secrets are read here.
static NSDictionary *queryAgy(void) {
    NSString *custom = trackerSetting(@"AGY");
    NSArray *candidates = custom ? @[ custom ] : @[
        @"~/.local/bin/agy", @"~/.gemini/bin/agy", @"/opt/homebrew/bin/agy", @"/usr/local/bin/agy"
    ];
    for (NSString *candidate in candidates) {
        NSString *path = candidate.stringByExpandingTildeInPath;
        if (!path.isAbsolutePath || ![NSFileManager.defaultManager isExecutableFileAtPath:path])
            continue;
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:path];
        task.currentDirectoryURL = [NSURL fileURLWithPath:NSHomeDirectory()];
        task.arguments = @[ @"usage", @"--json" ];
        task.standardInput = NSFileHandle.fileHandleWithNullDevice;
        task.standardError = NSFileHandle.fileHandleWithNullDevice;
        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        if (![task launchAndReturnError:nil])
            continue;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                           if (task.running)
                               [task terminate];
                       });
        NSData *output = [pipe.fileHandleForReading readDataToEndOfFile];
        [task waitUntilExit];
        if (task.terminationStatus)
            return nil;
        NSDictionary *data = dict(dict(dict(json(output))[@"command"])[@"data"]);
        NSMutableDictionary *sample = [@{@"time" : @((Count)time(NULL))} mutableCopy];
        for (NSDictionary *group in array(data[@"groups"])) {
            for (NSDictionary *b in array(dict(group)[@"buckets"])) {
                NSString *key = [dict(b)[@"id"] isEqual:@"gemini-weekly"] ? @"weekly"
                                : [dict(b)[@"id"] isEqual:@"gemini-5h"]   ? @"short"
                                                                          : nil;
                if (!key)
                    continue;
                double used = percent(b[@"remaining_fraction"], YES);
                if (used >= 0)
                    sample[key] = @[ @(used), @(timestamp(b[@"reset_time"]) / 1000) ];
            }
        }
        return sample.count > 1 ? sample : nil;
    }
    return nil;
}
static void readQuota(NSMutableData *events, ScanStats *stats, BOOL refresh) {
    NSString *file = [cachePath() stringByAppendingPathComponent:@"gemini-quota.json"];
    NSMutableArray *history =
        [array(json([NSData dataWithContentsOfFile:file])) mutableCopy] ?: [NSMutableArray array];
    Count now = time(NULL);
    static Count attempted;
    if (refresh && now - num(dict(history.lastObject)[@"time"]).longLongValue >= 300) {
        if (now - attempted >= 60) {
            attempted = now;
            NSDictionary *sample = queryAgy();
            if (sample) {
                [history addObject:sample];
                if (history.count > 10080)
                    [history removeObjectsInRange:NSMakeRange(0, history.count - 10080)];
                if (![[NSJSONSerialization dataWithJSONObject:history options:0
                                                        error:nil] writeToFile:file atomically:YES])
                    stats->errors++;
            } else
                stats->quotaError = YES;
        } else
            stats->quotaError = YES;
    }
    for (id row in history) {
        NSDictionary *sample = dict(row);
        NSArray *w = array(sample[@"weekly"]), *s = array(sample[@"short"]);
        Event e = {.ms = num(sample[@"time"]).longLongValue * 1000, .percent = -1, .shortPercent = -1};
        if (w.count == 2 && num(w[0])) {
            e.percent = [w[0] doubleValue];
            e.reset = num(w[1]).longLongValue;
        }
        if (s.count == 2 && num(s[0])) {
            e.shortPercent = [s[0] doubleValue];
            e.shortReset = num(s[1]).longLongValue;
        }
        if (e.ms)
            [events appendBytes:&e length:sizeof e];
    }
}

// The T3 Antigravity cache repeats generation records across databases.
// Keep a single record per generation ID and prefer the more specific model.
void importGemini(NSMutableData *events, ScanStats *stats, GeminiMode live) {
    if (live)
        readQuota(events, stats, live == GeminiRefreshQuota);
    NSString *path = geminiSnapshot();
    NSDictionary *attr = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if (!attr)
        return;
    if (attr.fileSize > 32 * 1024 * 1024) {
        stats->errors++;
        return;
    }
    static NSDate *last;
    static NSData *cached;
    if (live && [last isEqual:attr.fileModificationDate] && cached) {
        [events appendData:cached];
        return;
    }
    @autoreleasepool {
        NSDictionary *root = dict(json([NSData dataWithContentsOfFile:path]));
        NSArray *models = array(root[@"strings"]);
        if (!models || num(root[@"version"]).intValue != 1) {
            stats->errors++;
            return;
        }
        stats->bytes += attr.fileSize;
        stats->files++;
        NSMutableDictionary *byID = [NSMutableDictionary dictionary];
        for (id database in dict(root[@"databases"]).allValues) {
            for (id item in array(dict(database)[@"c"])) {
                NSArray *r = array(item);
                if (r.count < 9 || !num(r[1]) || [r[1] unsignedIntegerValue] >= models.count ||
                    !str(r[8]).length)
                    continue;
                NSString *name = str(models [[r[1] unsignedIntegerValue]]);
                if (![name hasPrefix:@"gemini-"])
                    continue;
                NSArray *prior = byID[r[8]];
                if (!prior || str(models [[prior[1] unsignedIntegerValue]]).length < name.length)
                    byID[r[8]] = r;
            }
        }
        NSMutableData *compact = [NSMutableData data];
        for (NSArray *r in byID.allValues) {
            Event e = {.ms = num(r[0]).longLongValue, .percent = -1, .shortPercent = -1};
            modelName(e.model, models [[r[1] unsignedIntegerValue]]);
            e.input = num(r[3]).longLongValue + num(r[5]).longLongValue;
            e.cached = num(r[4]).longLongValue;
            e.output = num(r[6]).longLongValue;
            e.total = e.input + e.cached + e.output;
            if (e.total > 0 && e.ms > 0)
                [compact appendBytes:&e length:sizeof e];
        }
        if (live) {
            last = attr.fileModificationDate;
            cached = compact;
        }
        [events appendData:compact];
    }
}

// Gemini CLI accounts can differ from Antigravity. Never merge their quotas.
static void geminiMessage(id message, NSMutableData *out) {
    NSDictionary *m = dict(message), *t = dict(m[@"tokens"]);
    if (!t || ![m[@"type"] isEqual:@"gemini"])
        return;
    Event e = {.ms = timestamp(m[@"timestamp"]), .percent = -1, .shortPercent = -1};
    modelName(e.model, m[@"model"]);
    e.cached = num(t[@"cached"]).longLongValue;
    e.input = MAX(0, num(t[@"input"]).longLongValue - e.cached);
    e.total = num(t[@"total"]).longLongValue;
    if (!e.total)
        e.total = e.cached + e.input + num(t[@"output"]).longLongValue + num(t[@"thoughts"]).longLongValue +
                  num(t[@"tool"]).longLongValue;
    e.output = MAX(0, e.total - e.input - e.cached);
    if (e.ms && e.total > 0)
        [out appendBytes:&e length:sizeof e];
}
void appendGeminiFile(NSString *path, NSMutableData *events, ScanStats *stats) {
    NSDictionary *attr = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if (attr.fileSize > 16 * 1024 * 1024) {
        stats->errors++;
        return;
    }
    NSData *data = [NSData dataWithContentsOfFile:path];
    stats->files++;
    stats->bytes += data.length;
    if ([path.pathExtension isEqual:@"json"]) {
        for (id m in array(dict(json(data))[@"messages"]))
            geminiMessage(m, events);
    } else {
        NSString *lines = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        [lines enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
            @autoreleasepool {
                geminiMessage(json([line dataUsingEncoding:NSUTF8StringEncoding]), events);
            }
        }];
    }
}
