#import "Usage.h"

// Each executable starts one process-lifetime stream. Batch writes during streaming responses.
static dispatch_block_t callback;
static BOOL scheduled;
static NSData *previous;
static void checkLogs(void) {
    @autoreleasepool {
        NSData *current = logSnapshot();
        if ([previous isEqualToData:current])
            return;
        previous = current;
        callback();
    }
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
    previous = logSnapshot();
    [NSTimer scheduledTimerWithTimeInterval:5
                                    repeats:YES
                                      block:^(NSTimer *timer) {
                                          checkLogs();
                                      }];
    NSArray *paths = @[
        [codexHome() stringByAppendingString:@"/sessions"],
        [codexHome() stringByAppendingString:@"/archived_sessions"]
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
