#pragma once
#import "Usage.h"

typedef struct {
    Count total, cached, output;
    double points;
    int hours;
} Band;
typedef struct {
    Band halves[2], bands[10];
    Count begin, end, total;
    int firstIndex, lastIndex, hours, skipped, crossed, splitBands;
    BOOL current;
} Curve;
NSData *quotaCurves(NSData *data, Count now);
NSString *curveCSV(NSData *curves);
double drain(Band band);
double efficiency(Band band);
double relativeDrain(Curve c);
NSString *stepCSV(NSData *steps);
