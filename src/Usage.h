#pragma once
#import <CoreServices/CoreServices.h>
#import <Foundation/Foundation.h>
typedef long long Count;
typedef struct {
    Count hour, total, cached, input, output, t3, seen, reset;
    double first, last;
    int flags;
} Hour;
enum { Partial = 1, Gap = 2, Reset = 4, Reversal = 8, Mixed = 16 };
typedef struct {
    int files, errors;
    Count bytes;
} ScanStats;
NSString *codexHome(void);
NSString *cachePath(void);
// Call from a single serial queue. Results contain an ordered array of Hour records.
typedef NSDictionary<NSString *, NSData *> Reports;
// Empty key = all models. Each other key contains one model's hourly rows.
Reports *scan(BOOL claude, ScanStats *stats);
NSString *claudeHome(void);
typedef struct {
    Count tokens;
    double points;
    int hours;
} Pool;
Pool poolHours(NSData *data, Count start, Count end);
double perPoint(Hour r);
double pooledRate(Pool pool);
double rollingRate(const Hour *rows, NSUInteger i);
NSDictionary *t3Summary(void);
NSString *t3Path(void);
NSString *t3CSV(NSDictionary *summary);
void setWatchSource(BOOL claude);
BOOL valid(Hour r);
NSString *stamp(Count seconds, NSString *format);
NSString *csv(NSData *data);
void startWatching(dispatch_block_t onChange);
NSData *logSnapshot(BOOL claude);
