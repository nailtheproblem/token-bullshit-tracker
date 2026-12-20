#pragma once
#import "Style.h"
#import "Usage.h"

enum { Width = 944, ToolbarHeight = 88, TableY = 451, RowHeight = 36 };
typedef NS_ENUM(NSInteger, ScreenMode) { UsageMode, RateMode, ModelsMode, ResetMode };
@interface Dashboard : NSView
@property NSData *data;
@property int offset;
@property BOOL failed;
@property Provider source;
@property BOOL five;
@property ScanStats stats;
@property NSData *account;
@property int resetIndex;
@property BOOL loading;
@property ScreenMode mode;
@property NSDictionary *snapshot;
@property Count now;
- (void)update;
@end
@interface Control : NSButton
@property BOOL primary;
@property BOOL tab;
@property BOOL segment;
@end
