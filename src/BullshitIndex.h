#pragma once
#import "Usage.h"

enum {
    ReferenceDays = 28,
    MinimumPeerDays = 3,
    MinimumPeerHours = 12,
    MinimumPeerPoints = 5,
    MinimumTargetHours = 3,
    MinimumExposure = 3,
    MinimumHourlyExposure = 1,
    MinimumCoverage = 50
};
typedef NS_ENUM(int, ScoreStatus) {
    ScoreReady,
    MissingReadings,
    ShortReference,
    FewHours,
    LowCoverage,
    LowExposure,
    SourceFailure,
    LowHourlyExposure,
    MissingSpeed
};

typedef struct {
    Count tokens, cached, output, endMS;
    Count accelerated, requested;
    double base, premium, baseNoCache, premiumNoCache;
    double points;
    int hours, runs, dips, days;
} ScorePool;

// Each reference is estimated independently for a particular target period and model.
@interface ScoreMatch : NSObject
@property NSString *model;
@property int plan;
@property ScorePool target, reference;
@property BOOL supported;
@property double expected;
@property (readonly) double speedAdjustment;
@end

@interface ScorePeriod : NSObject
@property Count start, raw; // UTC hour at the start of this KST day or clock hour, and raw tokens.
// Direct quota observations do not depend on historical model comparisons.
@property Pool measured;
@property (readonly) double tokensPerPercent;
@property uint32_t resetMask; // Bits 0...23 mark closed reset hours in the KST day.
@property BOOL partial;
@property ScoreStatus status;
@property int active, hours, referenceHours, referenceDays, supportedModels, dips, resets;
@property Count tokens;
// Speed breakdown uses matched tokens. Comparison coverage is stricter.
@property Count fast, ultra, speedUnknown, speedRequested;
@property Count acceleratedTarget, acceleratedReference, requestedTarget, requestedReference;
@property int speedSkipped;
@property double actual, expected, coverage, score, low, high;
@property double noDips, noCache, omitLow, omitHigh;
@property NSArray<ScoreMatch *> *matches;
@end

@interface ScoreHistory : NSObject
@property NSArray<ScorePeriod *> *days; // Most recent first, including days with no score.
@property Provider provider;
@property BOOL five, failed;
@property NSString *model;
@property Count now;
@property Reports *inputs; // Shared immutable scan results, never a second copy of each hour.
// Compute only the selected day, newest completed active hour first.
- (NSArray<ScorePeriod *> *)hoursForDay:(NSUInteger)index;
// The same closed-hour cutoff applies to the period totals and the detail list.
- (NSRange)intervals:(NSData *)steps forPeriod:(ScorePeriod *)period hourly:(BOOL)hourly;
@end

double excessShare(double actual, double expected);
int severity(double score);
NSString *scoreBand(double score);
NSString *scoreReason(ScoreStatus status);
NSString *roundingStatus(ScorePeriod *day);
NSString *speedSummary(ScorePeriod *period);
BOOL sameClosedReports(Reports *old, Reports *current, Count now);
ScoreHistory *scoreHistory(Reports *reports, Provider provider, BOOL five, NSString *model, Count now,
                           BOOL failed);
typedef NS_ENUM(int, ScoreExport) { DailyScores, HourlyScores, HourlyEvidence };
NSString *scoreCSV(ScoreHistory *history, ScoreExport format);
