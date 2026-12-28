#pragma once
#import <CoreServices/CoreServices.h>
#import <Foundation/Foundation.h>
typedef long long Count;
typedef NS_ENUM(NSInteger, Provider) { Codex, Claude, Gemini, GeminiCLI };
typedef struct {
    Count seen, reset;
    double used;
} Reading;
typedef NS_ENUM(int, ResetOrigin) {
    OriginUnknown,
    OriginScheduled,
    OriginLikelyBanked,
    OriginPossibleOpenAI,
    OriginBanked,
    OriginOpenAI,
    OriginOther,
    OriginNoManual,
    OriginAnnouncement
};
// Speed metadata describes only the matched (opening, closing] interval.
// Keep raw counts separate from the comparison's speed adjustment.
typedef struct {
    Count total, cached, output;
} SpeedTokens;
typedef struct {
    SpeedTokens fast, ultra;
    Count unknown, requested;
    int plan, hasPlan;
} SpeedMix;
// Hour snapshots are compared as bytes. Keep padding explicit and zero-initialised.
typedef struct {
    Count boundary, priorDeadline, nextDeadline, priorSeen, postTime, postID;
    // A scheduled reset from an earlier hour confirmed alongside a newer one.
    Count deferredReset;
    BOOL noManual, staged, estimated;
    unsigned char padBeforeOrigin;
    ResetOrigin origin;
    Count hour, total, cached, input, output, t3, seen, reset;
    Count startMS, endMS, prefix, unpaired, unpairedCached, unpairedOutput;
    double first, last, priorPeak;
    int flags, reserved;
    SpeedMix speed;
} Hour;
enum {
    Partial = 1,
    Gap = 2,
    Reset = 4,
    Reversal = 8,
    Mixed = 16,
    Single = 32,
    Interrupted = 64,
    Conflict = 128,
    Deadline = 256,
    InvalidTokens = 512
};
typedef struct {
    int files, errors;
    Reading weekly, shortTerm;
    BOOL quotaError;
    Count bytes, creditTime, credits, creditWeekly, creditShort;
} ScanStats;
NSString *codexHome(void);
NSString *cachePath(void);
NSString *trackerSetting(NSString *key);
// Call from a single serial queue. Results contain an ordered array of Hour records.
typedef NSDictionary<NSString *, NSData *> Reports;
// Empty key = all models. Each other key contains one model's hourly rows.
typedef struct {
    Count from, to, total; // Millisecond timestamps and local tokens between consecutive thresholds.
    int used;              // Closing whole percentage.
    uint8_t points, initial, gap, reserved; // A pause and a partial baseline can coexist.
} QuotaStep;
static inline BOOL wholeStep(QuotaStep s) {
    return s.points == 1 && !s.initial && !s.gap;
}
BOOL hasWholeSteps(NSData *steps);
// Ordered by closing timestamp. Each interval belongs to one KST hour or day.
NSRange stepRange(NSData *steps, Count startHour, Count endHour);
Reports *scan(Provider source, BOOL five, ScanStats *stats, NSData **steps);
Reports *scanLocal(Provider source, BOOL five, ScanStats *stats, NSData **steps);
// Refresh optional per-turn metadata on the next Codex index scan.
void refreshCodexSpeeds(void);
// CLI reports other than the index never need an external speed lookup.
Reports *scanUsage(Provider source, BOOL five, ScanStats *stats, NSData **steps);
NSString *claudeHome(void);
typedef struct {
    Count tokens;
    double points;
    int hours, runs;
    Count endMS;
} Pool;
Pool poolHours(NSData *data, Count start, Count end);
Count matched(Hour r);
// Preserve observed endpoints, but charge only points not counted earlier
// in this account window, including when viewing one model or calendar day.
static inline double quotaChange(Hour h) {
    return MAX(0., h.last - MAX(h.first, h.priorPeak));
}
typedef struct {
    double low, high;
} Range;
Range roundingScenario(Pool before, Pool after);
double perPoint(Hour r);
double pooledRate(Pool pool);
double rollingRate(const Hour *rows, NSUInteger i);
NSDictionary *t3Summary(void);
NSString *t3Path(void);
NSString *csvQuoted(NSString *text);
NSString *t3CSV(NSDictionary *summary);
void setWatchSource(Provider source);
NSString *providerName(Provider source);
NSString *providerLogs(void);
NSString *geminiHome(void);
NSString *geminiSnapshot(void);
typedef struct {
    Count at;
    BOOL estimated;
    ResetOrigin origin;
    BOOL noManual, staged;
    Count postTime, postID;
} Boundary;
typedef struct {
    Pool before, after;
    Count allBefore, allAfter;
    int hours;
} Comparison;
NSData *boundaries(NSData *rows);
NSIndexSet *splitResetHours(NSData *markers);
Comparison compareReset(NSData *data, Boundary b, int hours, Count now);
NSString *resetCSV(NSData *data, Count now);
BOOL valid(Hour r);
NSString *stamp(Count seconds, NSString *format);
NSString *csv(NSData *data, BOOL five);
void startWatching(dispatch_block_t onChange);


// A page of hours with actual token activity. Quota-only rows can still supply reset markers.
typedef struct {
    Hour rows[24];
    double rolling[24];
    Boundary markers[24];
    int resetCounts[24];
    int count, page, pages;
} ActivePage;
ActivePage activePage(NSData *data, NSData *account, int page, BOOL ratesOnly);
