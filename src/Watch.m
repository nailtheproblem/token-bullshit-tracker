#import "Usage.h"

// Each executable starts one process-lifetime stream. Batch writes during streaming responses.
static dispatch_block_t callback;
static BOOL scheduled, watchClaude;
void setWatchSource(BOOL claude) {
    watchClaude = claude;
}
static NSData *previous;
static void checkLogs(void) {
    static BOOL busy;
    if (busy)
        return;
    busy = YES;
    BOOL source = watchClaude;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            NSData *current = logSnapshot(source);
            dispatch_async(dispatch_get_main_queue(), ^{
                busy = NO;
                if (source != watchClaude || [previous isEqualToData:current])
                    return;
                previous = current;
                callback();
            });
        }
    });
}
static void changed(ConstFSEventStreamRef stream, void *context, size_t count, void *paths,
                    const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) {
    if (scheduled)
        return;
    scheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        scheduled = NO;
        checkLogs();
    });
}
void startWatching(dispatch_block_t onChange) {
    callback = [onChange copy];
    previous = logSnapshot(watchClaude);
    [NSTimer scheduledTimerWithTimeInterval:5
                                    repeats:YES
                                      block:^(NSTimer *timer) {
                                          checkLogs();
                                      }];
    NSArray *paths = @[
        [codexHome() stringByAppendingString:@"/sessions"],
        [codexHome() stringByAppendingString:@"/archived_sessions"],
        [claudeHome() stringByAppendingString:@"/projects"]
    ];
    FSEventStreamRef stream =
        FSEventStreamCreate(NULL, changed, NULL, (__bridge CFArrayRef)paths, kFSEventStreamEventIdSinceNow,
                            0.75, kFSEventStreamCreateFlagFileEvents);
    if (stream) {
        FSEventStreamSetDispatchQueue(stream, dispatch_get_main_queue());
        if (!FSEventStreamStart(stream)) {
            FSEventStreamInvalidate(stream);
            FSEventStreamRelease(stream);
        }
    }
}
