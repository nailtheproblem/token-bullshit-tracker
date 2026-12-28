#pragma once
#import "Usage.h"
typedef struct {
    Count ms, cumulative, total, cached, input, output, reset;
    double percent, shortPercent;
    Count shortReset;
    int t3;
    char model[80];
    uint8_t tier, plan, served, reserved;
    uint64_t turnKey;
} Event;

Count timestamp(NSString *str);
void modelName(char *out, id model);
void parseLimit(const char *line, size_t length, NSMutableData *events);
typedef NS_ENUM(int, GeminiMode) { GeminiHistory, GeminiCachedQuota, GeminiRefreshQuota };
void importGemini(NSMutableData *events, ScanStats *stats, GeminiMode live);
void appendGeminiFile(NSString *path, NSMutableData *events, ScanStats *stats);
