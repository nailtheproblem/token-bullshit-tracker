#import "CodexResets.h"
#import "Providers.h"
#import <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <signal.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

NSString *originTitle(ResetOrigin o) {
    switch (o) {
    case OriginScheduled:
        return @"Scheduled";
    case OriginLikelyBanked:
        return @"Likely banked reset";
    case OriginPossibleOpenAI:
        return @"Possible OpenAI reset";
    case OriginBanked:
        return @"Banked reset";
    case OriginOpenAI:
        return @"OpenAI reset";
    case OriginOther:
        return @"Other";
    case OriginNoManual:
        return @"No manual use";
    case OriginAnnouncement:
        return @"Likely OpenAI reset";
    default:
        return @"Unknown";
    }
}
NSString *originCode(ResetOrigin o) {
    return @[
        @"unknown", @"scheduled", @"likely_banked", @"possible_openai", @"banked_manual", @"openai_manual",
        @"other_manual", @"no_manual_use", @"likely_openai"
    ][o];
}
NSString *originEvidence(ResetOrigin o) {
    switch (o) {
    case OriginScheduled:
        return @"The previous deadline fell between two quota readings.";
    case OriginLikelyBanked:
        return @"One unexpired banked reset disappeared when the quota window changed. Redemption is "
               @"inferred.";
    case OriginPossibleOpenAI:
        return @"No banked reset was deducted. An OpenAI reset is possible, but the cause is unconfirmed.";
    case OriginNoManual:
        return @"No personal redemption reported. The source is unconfirmed.";
    case OriginAnnouncement:
        return @"A public reset announcement overlaps this change. Account eligibility is unconfirmed.";
    case OriginBanked:
    case OriginOpenAI:
    case OriginOther:
        return @"Source marked manually on this Mac.";
    default:
        return @"No matching credit records before and after this reset. A change in quota alone cannot "
               @"identify its source.";
    }
}

static NSString *const postsName = @"codex-reset-posts.json";
static NSString *const historyName = @"codex-reset-credits.json";
static NSString *const labelsName = @"codex-reset-labels.json";
static NSString *const supplementName = @"codex-reset-supplement.json";

// Keep only the identity of the four inputs, never thousands of decoded
// credit records. Detect both atomic replacement and in-place changes.
NSData *codexOriginVersion(void) {
    NSString *names[] = {historyName, postsName, supplementName, labelsName};
    struct {
        Count device, inode, size, modified, modifiedNS, changed, changedNS;
    } versions[sizeof names / sizeof names[0]] = {0};
    for (NSUInteger i = 0; i < sizeof names / sizeof names[0]; i++) {
        NSString *file = [cachePath() stringByAppendingPathComponent:names[i]];
        struct stat s;
        if (stat(file.fileSystemRepresentation, &s)) {
            if (errno != ENOENT)
                return nil;
            continue;
        }
        if (!S_ISREG(s.st_mode))
            return nil;
        versions[i] = (typeof(versions[i])){s.st_dev,
                                            (Count)s.st_ino,
                                            s.st_size,
                                            s.st_mtimespec.tv_sec,
                                            s.st_mtimespec.tv_nsec,
                                            s.st_ctimespec.tv_sec,
                                            s.st_ctimespec.tv_nsec};
    }
    return [NSData dataWithBytes:versions length:sizeof versions];
}
static NSDictionary *dict(id obj) {
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}
static NSNumber *num(id obj) {
    return [obj isKindOfClass:NSNumber.class] ? obj : nil;
}
static id load(NSString *name, Class type) {
    NSString *file = [cachePath() stringByAppendingPathComponent:name];
    if ([NSFileManager.defaultManager attributesOfItemAtPath:file error:nil].fileSize > 8 * 1024 * 1024)
        return nil;
    NSData *d = [NSData dataWithContentsOfFile:file];
    if (!d.length || d.length > 8 * 1024 * 1024)
        return nil;
    id value = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    return [value isKindOfClass:type] ? value : nil;
}
static BOOL save(id payload, NSString *name) {
    NSString *path = [cachePath() stringByAppendingPathComponent:name];
    return [[NSJSONSerialization dataWithJSONObject:payload options:0
                                              error:nil] writeToFile:path atomically:YES];
}
static NSString *labelKey(Count at, BOOL five) {
    return [NSString stringWithFormat:@"%@-%lld", five ? @"5h" : @"weekly", at];
}
static BOOL manual(ResetOrigin o) {
    return o >= OriginBanked && o <= OriginNoManual;
}
BOOL saveCodexOrigin(Count at, BOOL five, ResetOrigin origin) {
    if (!at || !(manual(origin) || origin == OriginUnknown))
        return NO;
    NSMutableDictionary *labels =
        [load(labelsName, NSDictionary.class) mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *key = labelKey(at, five);
    if (origin == OriginUnknown)
        [labels removeObjectForKey:key];
    else
        labels[key] = @(origin);
    return save(labels, labelsName);
}

// Do not persist backend account or credit identifiers, titles or descriptions.
static NSString *fingerprint(id value) {
    if (![value isKindOfClass:NSString.class] || ![value length])
        return nil;
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    return [[NSData dataWithBytes:digest length:16] base64EncodedStringWithOptions:0];
}
NSDictionary *creditSample(NSDictionary *result, Count now) {
    NSDictionary *summary = dict(result[@"rateLimitResetCredits"]);
    NSNumber *count = num(summary[@"availableCount"]);
    NSString *account = fingerprint(result[@"accountId"]);
    if (!count || count.longLongValue < 0 || !account)
        return nil;
    NSDictionary *windows =
        dict(dict(result[@"rateLimitsByLimitId"])[@"codex"]) ?: dict(result[@"rateLimits"]);
    id limit = windows[@"limitId"];
    if (limit && limit != NSNull.null && ![limit isEqual:@"codex"])
        return nil;
    NSMutableDictionary *row = [@{@"time" : @(now), @"account" : account, @"count" : count} mutableCopy];
    for (NSString *key in @[ @"primary", @"secondary" ]) {
        NSDictionary *w = dict(windows[key]);
        int duration = num(w[@"windowDurationMins"]).intValue;
        NSNumber *deadline = num(w[@"resetsAt"]);
        if (deadline.longLongValue > 0 && (duration == 300 || duration == 10080))
            row[duration == 300 ? @"5h" : @"weekly"] = deadline;
    }
    if (!row[@"weekly"] && !row[@"5h"])
        return nil;
    // A capped list or a pending redemption is not enough evidence to attribute a reset.
    NSArray *list = summary[@"credits"];
    if (![list isKindOfClass:NSArray.class] || list.count != count.unsignedIntegerValue)
        return row;
    NSMutableDictionary *available = [NSMutableDictionary dictionary];
    for (id item in list) {
        NSDictionary *credit = dict(item);
        NSString *key = fingerprint(credit[@"id"]);
        id expiry = credit[@"expiresAt"];
        if (!key || available[key] || ![credit[@"status"] isEqual:@"available"] ||
            ![credit[@"resetType"] isEqual:@"codexRateLimits"] ||
            !(expiry == NSNull.null || num(expiry).longLongValue > now))
            return row;
        available[key] = expiry == NSNull.null ? @0 : expiry;
    }
    row[@"available"] = available;
    return row;
}
static ResetOrigin compareCredits(NSDictionary *a, NSDictionary *b, Hour h, NSString *key) {
    Count from = num(a[@"time"]).longLongValue, to = num(b[@"time"]).longLongValue;
    if (!from || from >= h.boundary || to < h.boundary || to - from > 1800 ||
        h.priorDeadline <= h.boundary || h.nextDeadline <= h.boundary || num(a[key]).longLongValue <= 0 ||
        num(b[key]).longLongValue <= 0 || llabs(num(a[key]).longLongValue - h.priorDeadline) > 90 ||
        llabs(num(b[key]).longLongValue - h.nextDeadline) > 90 ||
        ![a[@"account"] isKindOfClass:NSString.class] || ![a[@"account"] isEqual:b[@"account"]])
        return OriginUnknown;
    NSDictionary *left = dict(a[@"available"]), *right = dict(b[@"available"]);
    if (!left || !right || !num(a[@"count"]) || !num(b[@"count"]) ||
        left.count != num(a[@"count"]).unsignedIntegerValue ||
        right.count != num(b[@"count"]).unsignedIntegerValue)
        return OriginUnknown;
    for (NSString *credit in left) {
        NSNumber *expiry = num(left[credit]);
        if (!expiry || (expiry.longLongValue && expiry.longLongValue <= to + 90))
            return OriginUnknown;
    }
    for (NSString *credit in right)
        if (![right[credit] isEqual:left[credit]])
            return OriginUnknown;
    if (left.count == right.count + 1)
        return OriginLikelyBanked;
    return left.count == right.count ? OriginPossibleOpenAI : OriginUnknown;
}
// Public timestamps only. Never include usage, account data or local dates in the request.
NSArray *resetAnnouncements(NSDictionary *feed) {
    NSArray *items = feed[@"data"];
    if (![items isKindOfClass:NSArray.class])
        return nil;
    NSMutableArray *posts = [NSMutableArray array];
    for (id raw in items) {
        NSDictionary *item = dict(raw), *source = dict(item[@"source"]);
        if (![item[@"reset_type"] isEqual:@"regular"] || ![source[@"type"] isEqual:@"x_post"] ||
            ![source[@"author"] isEqual:@"thsottiaux"])
            continue;
        if (posts.count >= 200)
            break;
        Count at = timestamp(item[@"announced_at"]) / 1000;
        NSString *token = item[@"id"];
        if (![token isKindOfClass:NSString.class] || token.longLongValue <= 0 || !at ||
            ![source[@"url"] isEqual:[NSString stringWithFormat:@"https://x.com/thsottiaux/status/%lld",
                                                                token.longLongValue]])
            continue;
        [posts addObject:@{@"time" : @(at), @"id" : @(token.longLongValue)}];
    }
    return posts;
}
BOOL syncAnnouncements(void) {
    if ([trackerSetting(@"RESET_FEED") isEqual:@"off"])
        return NO;
    NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.HTTPShouldSetCookies = NO;
    cfg.URLCredentialStorage = nil;
    cfg.timeoutIntervalForResource = 10;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    NSURL *url = [NSURL URLWithString:@"https://codex-resets.com/api/v1/resets"];
    __block NSArray *records = nil;
    NSURLSessionDataTask *task = [session
          dataTaskWithURL:url
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            if (!error && [response.URL isEqual:url] && [(NSHTTPURLResponse *)response statusCode] == 200 &&
                data.length && data.length < 1024 * 1024)
                records = resetAnnouncements(dict([NSJSONSerialization JSONObjectWithData:data
                                                                                  options:0
                                                                                    error:nil]));
            dispatch_semaphore_signal(done);
        }];
    [task resume];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    [session finishTasksAndInvalidate];
    if (!records.count)
        return NO;
    [NSFileManager.defaultManager createDirectoryAtPath:cachePath()
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
    NSMutableArray *all = [records mutableCopy];
    for (id previous in load(postsName, NSArray.class)) {
        if (all.count >= 200)
            break;
        if (dict(previous) && ![all containsObject:previous])
            [all addObject:previous];
    }
    return save(all, postsName);
}
static void monitorAnnouncements(dispatch_block_t updated) {
    static Count last;
    Count now = time(NULL);
    if (now - last < 1800 || [trackerSetting(@"RESET_FEED") isEqual:@"off"])
        return;
    last = now;
    NSString *file = [cachePath() stringByAppendingPathComponent:postsName];
    NSDate *modified =
        [NSFileManager.defaultManager attributesOfItemAtPath:file error:nil].fileModificationDate;
    if (modified && now - modified.timeIntervalSince1970 < 1800)
        return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            if (syncAnnouncements())
                dispatch_async(dispatch_get_main_queue(), updated);
        }
    });
}
static void matchAnnouncement(Hour *h, NSArray *posts) {
    if (!h->priorSeen || h->priorDeadline <= h->boundary || h->nextDeadline <= h->boundary)
        return;
    for (id raw in posts) {
        NSDictionary *post = dict(raw);
        Count t = num(post[@"time"]).longLongValue, identifier = num(post[@"id"]).longLongValue;
        if (!t || identifier <= 0 || t < h->priorSeen - 900 || t < h->boundary - 86400 ||
            t > h->boundary + 3600)
            continue;
        if (!h->postTime || llabs(t - h->boundary) < llabs(h->postTime - h->boundary)) {
            h->postTime = t;
            h->postID = identifier;
            h->staged = num(post[@"staged"]).boolValue;
        }
    }
}
void applyCodexOrigins(NSMutableData *rows, BOOL five, ScanStats *stats) {
    NSArray *history = load(historyName, NSArray.class);
    NSDictionary *last = dict(history.lastObject);
    stats->creditTime = num(last[@"time"]).longLongValue;
    stats->credits = num(last[@"count"]).longLongValue;
    stats->creditWeekly = num(last[@"weekly"]).longLongValue;
    stats->creditShort = num(last[@"5h"]).longLongValue;
    NSArray *posts = load(postsName, NSArray.class);
    NSArray *extra = load(supplementName, NSArray.class);
    if (extra.count)
        posts = [(posts ?: @[]) arrayByAddingObjectsFromArray:extra];
    NSDictionary *labels = load(labelsName, NSDictionary.class);
    Hour *data = rows.mutableBytes;
    NSUInteger j = 0;
    for (NSUInteger i = 0; i < rows.length / sizeof(Hour); i++) {
        Hour *h = &data[i];
        if (!h->boundary)
            continue;
        // Rows may already carry a previous annotation. A removed label or
        // post must disappear even if no new log line was appended.
        h->postTime = h->postID = 0;
        h->staged = h->noManual = NO;
        if (!h->estimated) {
            h->origin = OriginScheduled;
            continue;
        }
        ResetOrigin saved = num(labels[labelKey(h->boundary, five)]).intValue;
        h->noManual = saved == OriginNoManual;
        h->origin = manual(saved) && !h->noManual ? saved : OriginUnknown;
        matchAnnouncement(h, posts);
        if (h->origin != OriginUnknown)
            continue;
        while (j < history.count && num(dict(history[j])[@"time"]).longLongValue < h->boundary)
            j++;
        if (j && j < history.count)
            h->origin =
                compareCredits(dict(history[j - 1]), dict(history[j]), *h, five ? @"5h" : @"weekly");
        if (h->postTime && h->origin != OriginLikelyBanked)
            h->origin = OriginAnnouncement;
    }
}

// Short-lived stdio connection. The CLI manages sign-in. Only the read method is sent.
static NSDictionary *readCredits(void) {
    NSString *custom = trackerSetting(@"CODEX");
    NSArray *paths = custom ? @[ custom ] : @[
        @"~/.local/bin/codex", @"/opt/homebrew/bin/codex", @"/usr/local/bin/codex",
        @"/Applications/Codex.app/Contents/Resources/codex",
        @"/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
    ];
    NSString *executable = nil;
    for (NSString *candidate in paths) {
        NSString *path = candidate.stringByExpandingTildeInPath;
        if (path.isAbsolutePath && [NSFileManager.defaultManager isExecutableFileAtPath:path]) {
            executable = path;
            break;
        }
    }
    if (!executable)
        return nil;
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:executable];
    task.currentDirectoryURL = [NSURL fileURLWithPath:NSHomeDirectory()];
    task.arguments = @[ @"app-server", @"--listen", @"stdio://" ];
    NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
    task.standardInput = input;
    task.standardOutput = output;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:nil])
        return nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                       if (task.running)
                           [task terminate];
                   });
    NSString *request = @"{\"method\":\"initialize\",\"id\":0,\"params\":{\"clientInfo\":{\"name\":"
                        @"\"tbt\",\"title\":\"Token BS Tracker\",\"version\":\"1.10.0\"}}}\n"
                         "{\"method\":\"initialized\"}\n"
                         "{\"method\":\"account/rateLimits/"
                         "read\",\"id\":1,\"params\":{\"excludeResetCreditDetails\":false}}\n";
    NSDictionary *sample = nil;
    @try {
        NSMutableData *raw = [NSMutableData data];
        NSUInteger cursor = 0;
        if ([input.fileHandleForWriting writeData:[request dataUsingEncoding:NSUTF8StringEncoding]
                                            error:nil]) {
            while (raw.length < 1024 * 1024) {
                NSData *d = output.fileHandleForReading.availableData;
                if (!d.length)
                    break;
                [raw appendData:d];
                const char *bytes = raw.bytes;
                BOOL done = NO;
                while (cursor < raw.length) {
                    const char *nl = memchr(bytes + cursor, '\n', raw.length - cursor);
                    if (!nl)
                        break;
                    NSData *line = [raw subdataWithRange:NSMakeRange(cursor, nl - bytes - cursor)];
                    cursor = nl - bytes + 1;
                    NSDictionary *reply = dict([NSJSONSerialization JSONObjectWithData:line
                                                                               options:0
                                                                                 error:nil]);
                    if (![reply[@"id"] isEqual:@1] || reply[@"method"])
                        continue;
                    sample = creditSample(dict(reply[@"result"]), time(NULL));
                    done = YES;
                    break;
                }
                if (done)
                    break;
            }
        }
    } @catch (NSException *exception) {
        sample = nil;
    }
    [input.fileHandleForWriting closeAndReturnError:nil];
    [output.fileHandleForReading closeAndReturnError:nil];
    [task waitUntilExit];
    return sample;
}
BOOL syncCodexCredits(void) {
    [NSFileManager.defaultManager createDirectoryAtPath:cachePath()
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
    NSString *lock = [cachePath() stringByAppendingPathComponent:@"codex-reset-credits.lock"];
    int fd = open(lock.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0)
        return NO;
    BOOL saved = NO;
    if (flock(fd, LOCK_EX | LOCK_NB) == 0) {
        NSDictionary *row = readCredits();
        if (row) {
            NSMutableArray *a = [load(historyName, NSArray.class) mutableCopy] ?: [NSMutableArray array];
            if (num(dict(a.lastObject)[@"time"]).longLongValue < num(row[@"time"]).longLongValue) {
                [a addObject:row];
                if (a.count > 4096)
                    [a removeObjectsInRange:NSMakeRange(0, a.count - 4096)];
                saved = save(a, historyName);
            } else
                saved = YES;
        }
    }
    close(fd);
    return saved;
}
// Main queue. Read on a changed deadline and occasionally while Codex is active.
// Keep the UI and log watcher responsive if Codex is offline.
void monitorCodexCredits(ScanStats stats, dispatch_block_t updated) {
    static BOOL busy;
    if (!MAX(stats.weekly.seen, stats.shortTerm.seen))
        return;
    monitorAnnouncements(updated);
    static Count attempted;
    Count now = time(NULL);
    if (busy || now - attempted < 20 || [trackerSetting(@"CODEX") isEqual:@"off"])
        return;
    BOOL changed = (stats.weekly.reset && stats.creditWeekly && stats.weekly.seen > stats.creditTime &&
                    llabs(stats.weekly.reset - stats.creditWeekly) > 90) ||
                   (stats.shortTerm.reset && stats.creditShort && stats.shortTerm.seen > stats.creditTime &&
                    llabs(stats.shortTerm.reset - stats.creditShort) > 90);
    if (!changed && (now - stats.creditTime < 900 || now - attempted < 300))
        return;
    attempted = now;
    busy = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            BOOL ok = syncCodexCredits();
            dispatch_async(dispatch_get_main_queue(), ^{
                busy = NO;
                if (ok)
                    updated();
            });
        }
    });
}
