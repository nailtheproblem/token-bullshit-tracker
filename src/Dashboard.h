#pragma once
#import "Style.h"
#import "Usage.h"

enum { Width = 944, TableY = 451, RowHeight = 36 };
@interface Dashboard : NSView
@property NSData *data;
@property int offset;
@property BOOL failed;
@property Count now;
- (void)update;
@end
@interface Control : NSButton
@property BOOL primary;
@end
