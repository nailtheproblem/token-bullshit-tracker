#pragma once
#import "Dashboard.h"

NSString *fmt(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
NSString *number(Count value);
NSString *shortNumber(Count n);
NSString *rateNumber(double value, BOOL compact);
NSString *deltaLabel(double delta);
void label(NSString *s, CGFloat x, CGFloat y, CGFloat width, CGFloat size, NSColor *color, BOOL bold,
           BOOL right);
void glyph(NSString *name, CGFloat x, CGFloat y, CGFloat size, NSColor *color);
void rule(CGFloat x, CGFloat y, CGFloat w, CGFloat h);
void panel(NSRect rect);
@interface Dashboard (Hints)
- (void)showHintAt:(NSPoint)anchor
             title:(NSString *)title
             value:(NSString *)value
            detail:(NSString *)detail
              tint:(NSColor *)color;
@end
