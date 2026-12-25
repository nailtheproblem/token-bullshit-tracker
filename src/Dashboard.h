#pragma once
#import "Style.h"
#import "Usage.h"

enum {
    Width = 944,
    SidebarWidth = 212,
    RailWidth = 86,
    HeaderHeight = 132,
    BodyTop = 75,
    TableY = 506,
    RowHeight = 38
};
typedef NS_ENUM(NSInteger, ScreenMode) {
    UsageMode,
    RateMode,
    ModelsMode,
    ResetMode,
    CurveMode,
    TrendsMode,
    IndexMode
};
// The UI groups Codex usage under ChatGPT. Cache and export names stay stable.
NSString *providerTitle(Provider source);
@class TrendState, ScoreHistory;
@interface Dashboard : NSView
@property TrendState *trend;
@property ScoreHistory *scores;
@property int scoreOffset;
@property BOOL scoreHourly;
@property BOOL scoreComparison;
@property Count scoreHour; // Selected UTC hour, or zero to follow the latest completed hour.
@property NSPoint scorePointer;
@property (copy) void (^selectScore)(int offset, NSString *model);
@property NSData *data;
@property int offset;
@property int activeOffset;
@property BOOL ratesOnly;
@property (copy) void (^openReset)(Count at);
@property (readonly) int activePages;
@property BOOL failed;
@property Provider source;
@property BOOL five;
@property ScanStats stats;
@property NSData *account;
@property int resetIndex;
@property int cycleIndex;
@property NSData *cycles, *steps;
@property BOOL loading;
@property ScreenMode mode;
@property NSDictionary *snapshot;
@property Count now;
- (void)update;
- (NSString *)dateRange;
@end
@interface HeaderBar : NSView
@property (weak) Dashboard *dashboard;
@end
@interface Sidebar : NSView
@property NSImage *logo;
@property (weak) Dashboard *dashboard;
@end
typedef NS_ENUM(NSInteger, ButtonKind) {
    ActionButton,
    NavigationButton,
    ProviderButton,
    PagerButton,
    SidebarButton,
    FilterButton,
    ModelButton
};
@interface Control : NSButton
@property BOOL primary;
@property ButtonKind kind;
@end
