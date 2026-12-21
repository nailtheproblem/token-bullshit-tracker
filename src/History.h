#pragma once
#import "Usage.h"

enum { AllSources = -1, SourceCount = GeminiCLI + 1 };
typedef struct {
    Count input, cached, output, events;
} Volume;
typedef struct {
    Count hour;
    Volume volume;
} HistoryRow;

static inline void addVolume(Volume *total, Volume v) {
    total->input += v.input;
    total->cached += v.cached;
    total->output += v.output;
    total->events += v.events;
}

@interface HistorySeries : NSObject
@property Provider source;
@property NSString *model;
@property NSMutableData *rows;
@end

@interface History : NSObject
@property NSArray<HistorySeries *> *series;
@property int files, errors;
@property Count bytes, excluded;
@property Count firstHour, lastHour;
@property NSUInteger failedSources;
@end

// A file and token index only. This path never invokes a provider or a network client.
typedef void (^HistoryProgress)(Provider source, int files, Count bytes);
History *readHistory(NSInteger source, BOOL (^cancelled)(void), HistoryProgress progress);
