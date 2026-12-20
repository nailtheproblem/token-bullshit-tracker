#pragma once
#import <AppKit/AppKit.h>

static NSString *const product = @"Token usage shitting detector";
static NSColor *rgb(unsigned hex) {
    return [NSColor colorWithSRGBRed:((hex >> 16) & 255) / 255.
                               green:((hex >> 8) & 255) / 255.
                                blue:(hex & 255) / 255.
                               alpha:1];
}
static void rounded(NSRect r, CGFloat radius, NSColor *fill, NSColor *border) {
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
    if (fill) {
        [fill setFill];
        [path fill];
    }
    if (border) {
        [border setStroke];
        path.lineWidth = 1;
        [path stroke];
    }
}
static inline void badge(NSRect r) {
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:r.origin.x yBy:r.origin.y];
    [transform scaleBy:r.size.width / 40];
    [NSGraphicsContext saveGraphicsState];
    [transform concat];
    rounded(NSMakeRect(0, 0, 40, 40), 11, rgb(0x74efd0), nil);
    NSColor *dark = rgb(0x092a27);
    for (int i = 0; i < 3; i++) {
        CGFloat h = 9 + 5 * i;
        rounded(NSMakeRect(8 + 8.5 * i, 30 - h, 5.5, h), 2.75, dark, nil);
    }
    NSBezierPath *spark = [NSBezierPath bezierPath];
    for (int j = 0; j < 8; j++) {
        CGFloat angle = j * M_PI / 4, rad = j % 2 ? 2.2 : 6.6;
        NSPoint p = NSMakePoint(13 + cos(angle) * rad, 11 + sin(angle) * rad);
        if (j == 0)
            [spark moveToPoint:p];
        else
            [spark lineToPoint:p];
    }
    [spark closePath];
    [dark setFill];
    [spark fill];
    [NSGraphicsContext restoreGraphicsState];
}
