#pragma once
#import "Dashboard.h"
#import "Trends.h"

// Transient selection for local history. The live quota selection is independent.
@interface TrendState : NSObject
@property History *history;
@property TrendReport *report;
@property NSString *model, *progress;
@property NSInteger filter;
@property TrendMetric metric;
@property int offset, day;
@property BOOL monthly, loading;
@property Count readHour;
@property NSPoint pointer;
@property (copy) void (^changed)(BOOL scrollToTop);
- (void)selectProvider:(NSInteger)provider model:(NSString *)model;
- (void)selectOffset:(int)offset;
- (void)update:(Count)now;
@end

@interface Dashboard (TrendDrawing)
- (CGFloat)trendHeight;
- (NSString *)trendRange;
- (void)drawTrends;
- (void)trendClick:(NSPoint)point;
- (void)trendCursors;
@end
