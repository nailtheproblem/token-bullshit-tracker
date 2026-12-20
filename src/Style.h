#pragma once
#import <AppKit/AppKit.h>

static NSString *const product = @"Token usage shitting detector";
static NSColor *rgb(unsigned hex) {
    return [NSColor colorWithSRGBRed:((hex >> 16) & 255) / 255.
                               green:((hex >> 8) & 255) / 255.
                                blue:(hex & 255) / 255.
                               alpha:1];
}
// Shared AppKit palette. Keep chart and text colors distinct for legibility on graphite.
#define Ink rgb(0xf5f5f7)
#define Muted rgb(0xa5a6b0)
#define Accent rgb(0x76b7ff)
#define Blue rgb(0x338aff)
#define Amber rgb(0xffaf63)
#define Violet rgb(0xb4a0ff)
#define Border rgb(0x2b2b30)
#define Track rgb(0x36363d)
#define Panel rgb(0x1a1a1f)
#define Raised rgb(0x232328)
#define Base rgb(0x0e0e11)
#define White(a) [NSColor colorWithWhite:1 alpha:(a)]
static inline void rounded(NSRect r, CGFloat radius, NSColor *fill, NSColor *border) {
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
static inline void gradient(NSRect rect, CGFloat radius, NSColor *start, NSColor *end) {
    NSGradient *fill = [[NSGradient alloc] initWithStartingColor:start endingColor:end];
    [fill drawInBezierPath:[NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius]
                     angle:90];
}
