#pragma once
#import "Usage.h"

typedef struct {
    Count total, cached, output;
    double points;
    int hours, runs, dips;
    Count endMS;
} Band;
typedef struct {
    Band halves[2], bands[10], noDips[2], noPartial[2];
    Count begin, end, total;
    int firstIndex, lastIndex, hours, skipped, crossed, splitBands;
    BOOL current;
} Curve;
NSData *quotaCurves(NSData *data, Count now);
NSString *curveCSV(NSData *curves);
double drain(Band band);
double efficiency(Band band);
double relativeDrain(Curve c);
double contrast(Band a, Band b);
double uncachedContrast(Curve c);
Range curveScenario(Curve c);
NSString *stepCSV(NSData *steps);
NSString *intervalCSV(NSData *steps, Count now);
