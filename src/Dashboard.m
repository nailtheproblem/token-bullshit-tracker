#import "Dashboard.h"

#define Ink rgb(0xf2f5f7)
#define Muted rgb(0x9daaba)
#define Mint rgb(0x74efd0)
#define Amber rgb(0xffb779)
#define Border rgb(0x2b333e)
#define Panel rgb(0x181e27)
#define Base rgb(0x10151d)

static NSString *fmt(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *s = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    return s;
}
static NSString *number(Count value) {
    static NSNumberFormatter *nf;
    if (!nf) {
        nf = [NSNumberFormatter new];
        nf.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
        nf.numberStyle = NSNumberFormatterDecimalStyle;
    }
    return [nf stringFromNumber:@(value)];
}
static NSString *shortNumber(Count n) {
    if (n >= 1000000000)
        return fmt(@"%.2fB", n / 1e9);
    if (n >= 1000000)
        return fmt(@"%.2fM", n / 1e6);
    if (n >= 1000)
        return fmt(@"%.1fK", n / 1e3);
    return number(n);
}
static void label(NSString *s, CGFloat x, CGFloat y, CGFloat width, CGFloat size, NSColor *color, BOOL bold,
                  BOOL right) {
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.alignment = right ? NSTextAlignmentRight : NSTextAlignmentLeft;
    ps.lineBreakMode = NSLineBreakByTruncatingTail;
    NSFont *font =
        [NSFont monospacedDigitSystemFontOfSize:size
                                         weight:bold ? NSFontWeightSemibold : NSFontWeightRegular];
    [s drawInRect:NSMakeRect(x, y, width, size + 9)
        withAttributes:@{
            NSFontAttributeName : font,
            NSForegroundColorAttributeName : color,
            NSParagraphStyleAttributeName : ps
        }];
}
static void rule(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    [Border setFill];
    NSRectFill(NSMakeRect(x, y, w, h));
}
static void point(CGFloat x, CGFloat y, CGFloat r, NSColor *c) {
    [c setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - r, y - r, 2 * r, 2 * r)] fill];
}
@implementation Control
- (BOOL)isFlipped {
    return YES;
}
- (void)drawRect:(NSRect)dirty {
    BOOL pressed = self.highlighted;
    NSColor *fg = !self.enabled ? rgb(0x5a6575) : self.primary ? rgb(0x092a27) : Ink;
    NSColor *bg = self.primary ? (pressed ? rgb(0x4ec9a8) : Mint) : (pressed ? Border : Panel);
    rounded(NSInsetRect(self.bounds, 1, 1), 8, bg, self.primary ? nil : Border);
    BOOL iconOnly = !self.title.length;
    if (self.image) {
        NSImage *image =
            [self.image imageWithSymbolConfiguration:[NSImageSymbolConfiguration
                                                         configurationWithPointSize:13
                                                                             weight:NSFontWeightMedium]];
        NSRect r = NSMakeRect(iconOnly ? (NSWidth(self.bounds) - image.size.width) / 2 : 12,
                              (NSHeight(self.bounds) - image.size.height) / 2, image.size.width,
                              image.size.height);
        [NSGraphicsContext saveGraphicsState];
        CGContextBeginTransparencyLayer(NSGraphicsContext.currentContext.CGContext, NULL);
        [image drawInRect:r
                  fromRect:NSZeroRect
                 operation:NSCompositingOperationSourceOver
                  fraction:1
            respectFlipped:YES
                     hints:nil];
        [fg setFill];
        NSRectFillUsingOperation(r, NSCompositingOperationSourceIn);
        CGContextEndTransparencyLayer(NSGraphicsContext.currentContext.CGContext);
        [NSGraphicsContext restoreGraphicsState];
    }
    if (!iconOnly)
        label(self.title, self.image ? 34 : 12, 8, NSWidth(self.bounds) - 15, 13, fg, YES, NO);
}
@end

@implementation Dashboard {
    Hour slots[24], latest;
    Count start, end, total, t3, uncached, output, peak;
    double maxChange;
    int hover;
    NSTrackingArea *tracking;
}
- (BOOL)isFlipped {
    return YES;
}
- (BOOL)isOpaque {
    return YES;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (tracking)
        [self removeTrackingArea:tracking];
    tracking =
        [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                     options:NSTrackingActiveInKeyWindow | NSTrackingMouseMoved |
                                             NSTrackingMouseEnteredAndExited | NSTrackingInVisibleRect
                                       owner:self
                                    userInfo:nil];
    [self addTrackingArea:tracking];
}
- (void)mouseMoved:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    int i = NSPointInRect(p, NSMakeRect(64, 241, 816, 136)) ? (int)((p.x - 64) / 34) : -1;
    if (i != hover) {
        hover = i;
        self.needsDisplay = YES;
    }
}
- (void)mouseExited:(NSEvent *)e {
    hover = -1;
    self.needsDisplay = YES;
}
- (void)update {
    if (!self.now)
        self.now = time(NULL);
    end = self.now / 3600 + 1 - 24 * _offset;
    start = end - 24;
    hover = -1;
    memset(slots, 0, sizeof slots);
    latest = (Hour){0};
    total = t3 = output = uncached = 0;
    peak = 1;
    maxChange = 1;
    const Hour *rows = _data.bytes;
    int n = 0;
    for (NSUInteger i = 0; i < _data.length / sizeof(Hour); i++) {
        Hour r = rows[i];
        if (r.seen)
            latest = r;
        if (r.hour < start || r.hour >= end)
            continue;
        n++;
        slots[r.hour - start] = r;
        total += r.total;
        t3 += r.t3;
        output += r.output;
        uncached += r.input;
        peak = MAX(peak, r.total);
        if (valid(r))
            maxChange = MAX(maxChange, r.last - r.first);
    }
    [self setFrameSize:NSMakeSize(Width, TableY + RowHeight * MAX(3, n) + 82)];
    self.needsDisplay = YES;
}
- (void)drawSummary {
    badge(NSMakeRect(27, 21, 41, 41));
    label(product, 82, 16, 458, 22, Ink, YES, NO);
    label(fmt(@"%@  –  %@  KST", stamp(start * 3600, @"MMM d, HH:mm"),
              stamp(MIN(end * 3600, self.now), @"MMM d, HH:mm")),
          83, 46, 460, 13, Muted, NO, NO);
    rounded(NSMakeRect(27, 83, 890, 112), 13, Panel, Border);
    for (int i = 0; i < 3; i++)
        rule((int[]){258, 457, 675}[i], 102, 1, 73);
    int x[] = {48, 280, 479, 697};
    NSArray *names = @[ @"Total tokens", @"T3 Code tokens", @"Uncached input", @"Weekly quota used" ];
    NSArray *values = @[
        shortNumber(total), shortNumber(t3), shortNumber(uncached),
        latest.seen ? fmt(@"%g%%", latest.last) : @"—"
    ];
    NSArray *details = @[
        fmt(@"%@ cached", shortNumber(total - uncached - output)),
        total ? fmt(@"%.1f%% of total", 100. * t3 / total) : @"No activity",
        fmt(@"%@ output", shortNumber(output)),
        latest.reset ? fmt(@"Reset  %@", stamp(latest.reset, @"MMM d, HH:mm")) : @"Reset unavailable"
    ];
    for (int i = 0; i < 4; i++) {
        label(names[i], x[i], 100, 185, 13, Muted, NO, NO);
        label(_data ? values[i] : @"…", x[i] - 1, 119, 194, 29,
              i == 0   ? Mint
              : i == 3 ? Amber
                       : Ink,
              YES, NO);
        label(details[i], x[i], 161, 196, 12, Muted, NO, NO);
    }
    if (latest.seen) {
        rounded(NSMakeRect(786, 136, 108, 6), 3, Border, nil);
        rounded(NSMakeRect(786, 136, MIN(108, 1.08 * latest.last), 6), 3, Amber, nil);
    }
}
- (void)drawGraph {
    label(@"Hourly usage", 28, 217, 245, 17, Ink, YES, NO);
    rounded(NSMakeRect(606, 224, 17, 9), 3, Mint, nil);
    label(@"Tokens", 631, 219, 68, 13, Muted, NO, NO);
    [Amber setFill];
    NSRectFill(NSMakeRect(703, 228, 20, 2));
    point(713, 229, 4, Amber);
    label(@"Quota change (pp)", 732, 219, 180, 13, Muted, NO, NO);
    const int floorY = 355, range = 96;
    double scale = pow(10, floor(log10((double)peak)));
    double axis = ceil(peak / scale * 2) * scale / 2;
    for (int j = 0; j < 3; j++) {
        int y = floorY - j * range / 2;
        rule(64, y, 816, 1);
        label(shortNumber(llround(axis * j / 2)), 7, y - 7, 50, 11, Muted, NO, YES);
        label(fmt(@"%g", maxChange * j / 2), 891, y - 7, 44, 11, Muted, NO, NO);
    }
    NSBezierPath *path = [NSBezierPath bezierPath];
    BOOL join = NO;
    for (int i = 0; i < 24; i++) {
        CGFloat x = 81 + 34 * i;
        Hour r = slots[i];
        if (i == hover)
            rounded(NSMakeRect(x - 16, 253, 32, 106), 6, [Ink colorWithAlphaComponent:.07], nil);
        if (r.total) {
            CGFloat h = MAX(2, range * r.total / axis);
            rounded(NSMakeRect(x - 10, floorY - h, 20, h), 4, i == hover ? Mint : rgb(0x52cbae), nil);
        }
        label(fmt(@"%02lld", (start + i + 9) % 24), x - 7, 365, 25, 11, i == hover ? Ink : Muted, NO, NO);
        if (!valid(r) || !r.hour) {
            join = NO;
            continue;
        }
        NSPoint p = NSMakePoint(x, floorY - range * (r.last - r.first) / maxChange);
        if (join && !(r.flags & Partial))
            [path lineToPoint:p];
        else
            [path moveToPoint:p];
        join = YES;
    }
    path.lineWidth = 2.2;
    path.lineJoinStyle = NSLineJoinStyleRound;
    [Amber setStroke];
    [path stroke];
    for (int i = 0; i < 24; i++) {
        Hour r = slots[i];
        if (!valid(r) || !r.hour)
            continue;
        CGFloat x = 81 + 34 * i, y = floorY - range * (r.last - r.first) / maxChange;
        point(x, y, 5, Base);
        point(x, y, 3.4, Amber);
    }
    if (hover >= 0) {
        Hour r = slots[hover];
        CGFloat x = hover < 17 ? 100 + 34 * hover : -137 + 34 * hover;
        rounded(NSMakeRect(x, 262, 198, 81), 10, rgb(0x222c38), rgb(0x424f5e));
        label(stamp((start + hover) * 3600, @"MMM d, HH:mm 'KST'"), x + 13, 272, 178, 12, Ink, YES, NO);
        label(r.hour ? fmt(@"%@ tokens", number(r.total)) : @"No activity recorded", x + 13, 293, 178, 13,
              Mint, YES, NO);
        label(r.hour && valid(r) ? fmt(@"Quota change   +%g pp", r.last - r.first)
                                 : @"No comparable samples",
              x + 13, 315, 178, 12, Amber, NO, NO);
    }
}
- (void)drawTable {
    label(@"Hourly breakdown", 28, 397, 210, 17, Ink, YES, NO);
    label(latest.seen ? fmt(@"Last quota sample   %@ KST", stamp(latest.seen, @"MMM d, HH:mm"))
                      : @"No weekly quota samples",
          537, 400, 378, 12, Muted, NO, YES);
    NSArray *titles = @[
        @"Hour", @"Total tokens", @"Uncached in", @"Output", @"Weekly used", @"Change", @"pp / 1M",
        @"Sample"
    ];
    int left[] = {38, 136, 268, 378, 468, 603, 689, 793}, width[] = {97, 120, 100, 80, 119, 75, 78, 123};
    rounded(NSMakeRect(27, 423, 890, 28), 6, Panel, nil);
    for (int i = 0; i < 8; i++)
        label(titles[i], left[i], 429, width[i], 12, Muted, YES, i > 0 && i < 7);
    int n = 0;
    for (int i = 23; i >= 0; i--) {
        Hour r = slots[i];
        if (!r.hour)
            continue;
        int y = TableY + n++ * RowHeight;
        if (i == hover)
            rounded(NSMakeRect(27, y, 890, RowHeight), 4, [Mint colorWithAlphaComponent:.07], nil);
        BOOL ok = valid(r);
        NSString *note = r.flags & Reset      ? @"Reset"
                         : r.flags & Gap      ? @"Gap"
                         : r.flags & Reversal ? @"Dip"
                         : r.flags & Partial  ? @"Partial"
                         : r.first < 0        ? @"No quota"
                                              : @"";
        if (r.hour == self.now / 3600)
            note = note.length ? fmt(@"Current · %@", note) : @"Current";
        NSArray *cells = @[
            stamp(r.hour * 3600, @"MMM d, HH:mm"), number(r.total), number(r.input), number(r.output),
            r.first >= 0 ? fmt(@"%g → %g%%", r.first, r.last) : @"—",
            ok ? fmt(@"+%g pp", r.last - r.first) : @"—",
            ok && r.total ? fmt(@"%.4f", (r.last - r.first) * 1e6 / r.total) : @"—", note
        ];
        for (int k = 0; k < 8; k++)
            label(cells[k], left[k], y + 10, width[k], k == 7 ? 12 : 13,
                  k == 7                             ? Muted
                  : k == 1                           ? Mint
                  : k == 5 && ok && r.last > r.first ? Amber
                                                     : Ink,
                  k == 1, k > 0 && k < 7);
        rule(28, y + RowHeight - 1, 888, 1);
    }
    if (!n)
        label(_data ? @"No Codex usage recorded in this period." : @"Reading Codex usage…", 38, 475, 690,
              14, Muted, NO, NO);
    int y = TableY + MAX(n, 3) * RowHeight + 14;
    label(_failed ? @"Some records could not be processed. Check file access and free disk space."
                  : @"Tokens reflect this Mac. Weekly quota covers the full account. Changes are measured "
                    @"in percentage points (pp).",
          28, y, 895, 12, _failed ? Amber : Muted, NO, NO);
    label(@"A dash indicates missing data, a reset or a change across a gap longer than 30 minutes. "
          @"Rounded readings can hide small changes.",
          28, y + 21, 895, 12, Muted, NO, NO);
}
- (void)drawRect:(NSRect)dirty {
    [Base setFill];
    NSRectFill(dirty);
    [self drawSummary];
    [self drawGraph];
    [self drawTable];
}
@end
