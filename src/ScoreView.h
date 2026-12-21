#pragma once
#import "BullshitIndex.h"
#import "Dashboard.h"

@interface Dashboard (ScoreDrawing)
- (CGFloat)scoreHeight;
- (NSString *)scoreRange;
- (void)drawScore;
- (void)scoreClick:(NSPoint)point;
- (void)scoreCursors;
@end
