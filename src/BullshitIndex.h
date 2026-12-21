#pragma once
#import "Usage.h"

enum {
    ReferenceDays = 28,
    MinimumPeerDays = 3,
    MinimumPeerHours = 12,
    MinimumPeerPoints = 5,
    MinimumTargetHours = 3,
    MinimumExposure = 3,
    MinimumCoverage = 50
};
typedef NS_ENUM(int, ScoreStatus) {
    ScoreReady,
    MissingReadings,
    ShortReference,
    FewHours,
    LowCoverage,
    LowExposure,
    SourceFailure
};

typedef struct {
    Count tokens, cached, output, endMS;
    double points;
    int hours, runs, dips, days;
} ScorePool;

// Each reference is estimated independently for a particular target day and model.
@interface ScoreMatch : NSObject
@property NSString *model;
@property ScorePool target, reference;
@property BOOL supported;
@property double expected;
@end

@interface ScoreDay : NSObject
@property Count start, raw;
@property BOOL partial;
@property ScoreStatus status;
@property int active, hours, referenceHours, referenceDays, supportedModels, dips, resets;
@property Count tokens;
@property double actual, expected, coverage, score, low, high;
@property double noDips, noCache, omitLow, omitHigh;
@property NSArray<ScoreMatch *> *matches;
@end

@interface ScoreHistory : NSObject
@property NSArray<ScoreDay *> *days; // Most recent first, including days with no score.
@property Provider provider;
@property BOOL five, failed;
@property NSString *model;
@property Count now;
@property Reports *inputs; // Shared immutable scan results, never a second copy of each hour.
@end

double excessShare(double actual, double expected);
int severity(double score);
NSString *scoreBand(double score);
NSString *scoreReason(ScoreStatus status);
NSString *roundingStatus(ScoreDay *day);
BOOL sameClosedReports(Reports *old, Reports *current, Count now);
ScoreHistory *scoreHistory(Reports *reports, Provider provider, BOOL five, NSString *model, Count now,
                           BOOL failed);
NSString *scoreCSV(ScoreHistory *history, BOOL evidence);
