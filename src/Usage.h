#pragma once
#import <CoreServices/CoreServices.h>
#import <Foundation/Foundation.h>
typedef long long Count;
typedef struct {
    Count hour, total, cached, input, output, t3, seen, reset;
    double first, last;
    int flags;
} Hour;
enum { Partial = 1, Gap = 2, Reset = 4, Reversal = 8 };
typedef struct {
    int files, errors;
    Count bytes;
} ScanStats;
NSString *codexHome(void);
NSString *cachePath(void);
// Call from a single serial queue. Results contain an ordered array of Hour records.
NSData *scan(NSString *root, NSString *dir, ScanStats *stats);
BOOL valid(Hour r);
NSString *stamp(Count seconds, NSString *format);
NSString *csv(NSData *data);
void startWatching(dispatch_block_t onChange);
NSData *logSnapshot(void);
