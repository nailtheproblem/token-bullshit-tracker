#pragma once
#import "Style.h"
#import "Usage.h"

enum { Width = 944, ToolbarHeight = 45, TableY = 451, RowHeight = 36 };
typedef NS_ENUM(NSInteger, ScreenMode) { UsageMode, RateMode, ModelsMode };
@interface Dashboard : NSView
@property NSData *data;
@property int offset;
@property BOOL failed;
@property BOOL claude;
@property ScreenMode mode;
@property NSDictionary *snapshot;
@property Count now;
- (void)update;
@end
@interface Control : NSButton
@property BOOL primary;
@end
