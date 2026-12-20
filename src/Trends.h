#pragma once
#import "History.h"

typedef NS_ENUM(int, TrendMetric) { TotalVolume, LessCache, InputVolume, CacheVolume, OutputVolume };
typedef NS_ENUM(int, TrendDetail) { PeriodDetail, DayDetail, HourDetail };
enum { TrendPeriods = 12, MaxDays = 31 };
typedef struct {
    Count start, stop, end; // KST calendar boundaries as Unix hours, half open.
} TrendPeriod;
typedef struct {
    Volume current, previous;
} TrendPair;
typedef struct {
    TrendPeriod period;
    Volume volume;
} TrendColumn;

@interface ModelTrend : NSObject
@property Provider source;
@property NSString *model;
@property TrendPair pair;
@end

@interface TrendReport : NSObject {
  @public
    TrendPair sources[SourceCount], days[MaxDays], hours[MaxDays * 24];
    Volume heat[7][24];
    TrendColumn columns[TrendPeriods];
}
@property TrendPair overall;
@property TrendPeriod current, previous;
@property NSArray<ModelTrend *> *models;
@property NSInteger filter;
@property NSString *model;
@property TrendMetric metric;
@property BOOL monthly, incomplete;
@property int offset, maxOffset, oldestColumn;
@property Count firstHour, lastHour;
@end

Count volumeFor(Volume v, TrendMetric metric);
NSString *metricName(TrendMetric metric);
TrendPeriod trendPeriod(Count now, BOOL monthly, int offset);
int periodOffset(Count now, BOOL monthly, Count hour);
BOOL comparable(TrendReport *report);
double volumeChange(TrendPair pair, TrendMetric metric);
double dailyPace(Volume v, TrendMetric metric, TrendPeriod period);
TrendReport *trendReport(History *history, Count now, BOOL monthly, int offset, NSInteger source,
                         NSString *model, TrendMetric metric);
NSString *trendCSV(TrendReport *report, TrendDetail detail);
