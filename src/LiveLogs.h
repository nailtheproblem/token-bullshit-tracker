#pragma once
#import "LogReader.h"

// Each run retains a cache buffer while the heap points into its event records.
typedef struct {
    const Event *cursor, *end;
} EventRun;
@interface LiveLogs : NSObject
@property (nonatomic) NSMutableDictionary<NSNumber *, NSData *> *files;
- (void)add:(NSData *)data offset:(NSUInteger)offset;
- (EventRun *)heap:(NSUInteger *)length;
@end
BOOL nextEvent(EventRun *heap, NSUInteger *length, Event *out);
LiveLogs *liveLogs(Provider source, NSString *dir, NSDictionary *previous, Count latest, ScanStats *stats,
                   BOOL *incremental);
