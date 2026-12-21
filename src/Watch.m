#import "LogReader.h"
#include <sys/stat.h>

// The main queue owns the stream. The metadata worker never parses logs.
// Only a handful of open writers need the five-second fallback. Reconcile the
// whole directory once a minute as insurance against missing FSEvents.
enum { RecentFiles = 8 };
typedef struct {
    Count inode, size, mtime, birth;
} Identity;
static Identity identity(const struct stat *st) {
    LogCursor h = logIdentity(st);
    return (Identity){h.inode, h.size, h.mtime, h.birth};
}
@interface Observation : NSObject
@property NSData *all, *recent;
@property NSArray<NSString *> *paths;
@end
@implementation Observation
@end

static NSData *probe(Provider source, NSArray<NSString *> *paths) {
    NSMutableData *data = [NSMutableData data];
    for (NSString *path in paths) {
        struct stat st;
        Identity file = {0};
        if (lstat(path.fileSystemRepresentation, &st) == 0)
            file = identity(&st);
        [data appendBytes:&file length:sizeof file];
    }
    if (source == Gemini) {
        // Sample Antigravity at most every five minutes, even if no files move.
        const Identity *files = data.bytes;
        Count updated = files[paths.count - 1].mtime / 1000000000;
        Count slot = (time(NULL) - updated) / 300;
        [data appendBytes:&slot length:sizeof slot];
    }
    return data;
}
static Observation *observe(Provider source) {
    Observation *o = [Observation new];
    NSMutableData *all = [NSMutableData data];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    Count times[RecentFiles] = {0};
    Count *recent = times;
    int errors = visitLogs(source, NO, ^BOOL(FTSENT *entry) {
        Identity current = identity(entry->fts_statp);
        [all appendBytes:&current length:sizeof current];
        NSUInteger i = 0;
        while (i < paths.count && recent[i] >= current.mtime)
            i++;
        if (i < RecentFiles) {
            NSString *path = [NSString stringWithUTF8String:entry->fts_path];
            if (path) {
                memmove(recent + i + 1, recent + i, (RecentFiles - i - 1) * sizeof(Count));
                recent[i] = current.mtime;
                [paths insertObject:path atIndex:i];
                if (paths.count > RecentFiles)
                    [paths removeLastObject];
            }
        }
        return YES;
    });
    [all appendBytes:&errors length:sizeof errors];
    [paths addObject:t3Path()];
    if (source == Codex)
        for (NSString *name in @[
                 @"codex-reset-credits.json", @"codex-reset-labels.json", @"codex-reset-posts.json",
                 @"codex-reset-supplement.json"
             ])
            [paths addObject:[cachePath() stringByAppendingPathComponent:name]];
    if (source == Gemini) {
        [paths addObject:geminiSnapshot()];
        [paths addObject:[cachePath() stringByAppendingPathComponent:@"gemini-quota.json"]];
    }
    o.paths = paths;
    o.all = all;
    o.recent = probe(source, paths);
    return o;
}
static dispatch_block_t callback;
static FSEventStreamRef stream;
static Observation *previous;
static BOOL scheduled, busy, pending;
static Provider watched;
static NSUInteger generation;
static void check(BOOL full) {
    if (busy) {
        pending |= full;
        return;
    }
    busy = YES;
    Provider source = watched;
    NSUInteger current = generation;
    Observation *old = previous;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            BOOL quick = !full && old && [old.recent isEqualToData:probe(source, old.paths)];
            Observation *next = quick ? old : observe(source);
            BOOL changed = !quick && (!old || ![next.all isEqualToData:old.all] ||
                                      ![next.recent isEqualToData:old.recent]);
            dispatch_async(dispatch_get_main_queue(), ^{
                @autoreleasepool {
                    busy = NO;
                    if (current == generation) {
                        previous = next;
                        if (changed)
                            callback();
                    }
                    if (pending) {
                        pending = NO;
                        check(YES);
                    }
                }
            });
        }
    });
}
static void changed(ConstFSEventStreamRef sender, void *context, size_t count, void *paths,
                    const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) {
    if (sender != stream || scheduled)
        return;
    scheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 350 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        scheduled = NO;
        check(YES);
    });
}
static void subscribe(void) {
    if (stream) {
        FSEventStreamStop(stream);
        FSEventStreamInvalidate(stream);
        FSEventStreamRelease(stream);
        stream = NULL;
    }
    NSArray *paths = logFolders(watched, NO);
    if (!paths.count)
        return;
    stream =
        FSEventStreamCreate(NULL, changed, NULL, (__bridge CFArrayRef)paths, kFSEventStreamEventIdSinceNow,
                            0.25, kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot);
    if (stream) {
        FSEventStreamSetDispatchQueue(stream, dispatch_get_main_queue());
        if (!FSEventStreamStart(stream)) {
            FSEventStreamInvalidate(stream);
            FSEventStreamRelease(stream);
            stream = NULL;
        }
    }
}
void setWatchSource(Provider source) {
    if (watched == source)
        return;
    generation++;
    watched = source;
    if (callback) {
        subscribe();
        previous = nil;
        check(YES);
    }
}
void startWatching(dispatch_block_t onChange) {
    callback = [onChange copy];
    subscribe();
    previous = observe(watched);
    __block int ticks = 0;
    NSTimer *timer =
        [NSTimer scheduledTimerWithTimeInterval:5
                                        repeats:YES
                                          block:^(NSTimer *t) {
                                              ticks = (ticks + 1) % 12;
                                              check(ticks == 0 || (!stream && watched != Gemini));
                                          }];
    timer.tolerance = 0.5;
}
