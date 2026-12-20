#pragma once
#import "Usage.h"
typedef struct {
    Count ms, cumulative, total, cached, input, output, reset;
    double percent, shortPercent;
    Count shortReset;
    int t3;
    char model[80];
} Event;

Count timestamp(NSString *str);
void modelName(char *out, id model);
void parseLimit(const char *line, size_t length, NSMutableData *events);
void importGemini(Provider source, NSMutableData *events, ScanStats *stats);
void appendGeminiFile(NSString *path, NSMutableData *events, ScanStats *stats);
