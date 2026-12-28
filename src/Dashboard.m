#import "Dashboard.h"
#import "CodexResets.h"
#import "Curve.h"
#import "Drawing.h"
#import "ScoreView.h"
#import "TrendView.h"

NSString *fmt(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *s = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    return s;
}
NSString *number(Count value) {
    static NSNumberFormatter *nf;
    if (!nf) {
        nf = [NSNumberFormatter new];
        nf.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
        nf.numberStyle = NSNumberFormatterDecimalStyle;
    }
    return [nf stringFromNumber:@(value)];
}
NSString *shortNumber(Count n) {
    if (n >= 1000000000)
        return fmt(@"%.2fB", n / 1e9);
    if (n >= 1000000)
        return fmt(@"%.2fM", n / 1e6);
    if (n >= 1000)
        return fmt(@"%.1fK", n / 1e3);
    return number(n);
}
static NSString *pct(double n) {
    if (fabs(n - round(n)) < 0.00001)
        return fmt(@"%.0f", n);
    return fmt(@"%.2f", n);
}
NSString *rateNumber(double value, BOOL compact) {
    if (!isfinite(value))
        return @"—";
    if (value >= (compact ? 1e12 : 1e15))
        return fmt(@"%.2g", value);
    return compact ? shortNumber(llround(value)) : number(llround(value));
}
static NSString *rateLabel(double rate) {
    return rateNumber(rate, YES);
}
NSString *deltaLabel(double delta) {
    return isfinite(delta) ? fmt(@"%+.1f%%", delta) : @"—";
}
void label(NSString *s, CGFloat x, CGFloat y, CGFloat width, CGFloat size, NSColor *color, BOOL bold,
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
void rule(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    [Border setFill];
    NSRectFill(NSMakeRect(x, y, w, h));
}
static void point(CGFloat x, CGFloat y, CGFloat r, NSColor *c) {
    [c setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - r, y - r, 2 * r, 2 * r)] fill];
}
static void symbol(NSImage *image, NSPoint center, CGFloat size, NSColor *color) {
    if (!image)
        return;
    NSImage *icon = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration
                                                            configurationWithPointSize:size
                                                                                weight:NSFontWeightMedium]];
    NSRect r = NSMakeRect(round(center.x - icon.size.width / 2), round(center.y - icon.size.height / 2),
                          icon.size.width, icon.size.height);
    [NSGraphicsContext saveGraphicsState];
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextBeginTransparencyLayerWithRect(ctx, NSInsetRect(r, -1, -1), NULL);
    [icon drawInRect:r
              fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver
              fraction:1
        respectFlipped:YES
                 hints:nil];
    [color setFill];
    NSRectFillUsingOperation(r, NSCompositingOperationSourceIn);
    CGContextEndTransparencyLayer(ctx);
    [NSGraphicsContext restoreGraphicsState];
}
void glyph(NSString *name, CGFloat x, CGFloat y, CGFloat size, NSColor *color) {
    symbol([NSImage imageWithSystemSymbolName:name accessibilityDescription:nil], NSMakePoint(x, y), size,
           color);
}
void panel(NSRect rect) {
    rounded(NSInsetRect(rect, .5, .5), 15, Panel, Border);
}
static void meter(CGFloat x, CGFloat y, CGFloat w, double percentage) {
    rounded(NSMakeRect(x, y, w, 5), 2.5, White(.11), nil);
    if (percentage > 0)
        rounded(NSMakeRect(x, y, MAX(2, w * MIN(100, percentage) / 100.), 5), 2.5,
                percentage >= 90 ? Amber : Blue, nil);
}
NSString *providerTitle(Provider source) {
    return source == Codex ? @"ChatGPT" : providerName(source);
}
static void providerIcon(Provider p, NSImage *image, CGFloat x, CGFloat y) {
    if (p == Codex) {
        // The mark occupies the central half of the supplied SVG.
        [image drawInRect:NSMakeRect(x - 20, y - 20, 40, 40)
                  fromRect:NSZeroRect
                 operation:NSCompositingOperationSourceOver
                  fraction:1
            respectFlipped:YES
                     hints:nil];
    } else if (p == Claude) {
        [NSGraphicsContext saveGraphicsState];
        CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
        CGContextTranslateCTM(ctx, x, y);
        for (int i = 0; i < 12; i++) {
            CGContextRotateCTM(ctx, M_PI / 6);
            rounded(NSMakeRect(-1.05, -9, 2.1, 10), 1, rgb(0xf39572), nil);
        }
        [NSGraphicsContext restoreGraphicsState];
    } else {
        NSBezierPath *star = [NSBezierPath bezierPath];
        [star moveToPoint:NSMakePoint(x, y - 11)];
        [star curveToPoint:NSMakePoint(x + 11, y)
             controlPoint1:NSMakePoint(x + 1.5, y - 4)
             controlPoint2:NSMakePoint(x + 4, y - 1.5)];
        [star curveToPoint:NSMakePoint(x, y + 11)
             controlPoint1:NSMakePoint(x + 4, y + 1.5)
             controlPoint2:NSMakePoint(x + 1.5, y + 4)];
        [star curveToPoint:NSMakePoint(x - 11, y)
             controlPoint1:NSMakePoint(x - 1.5, y + 4)
             controlPoint2:NSMakePoint(x - 4, y + 1.5)];
        [star curveToPoint:NSMakePoint(x, y - 11)
             controlPoint1:NSMakePoint(x - 4, y - 1.5)
             controlPoint2:NSMakePoint(x - 1.5, y - 4)];
        [star closePath];
        [[[NSGradient alloc] initWithStartingColor:rgb(0x50b6ff) endingColor:Violet] drawInBezierPath:star
                                                                                                angle:45];
    }
}
@implementation Control {
    NSTrackingArea *_area;
    BOOL _hover;
}
- (BOOL)isFlipped {
    return YES;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_area)
        [self removeTrackingArea:_area];
    _area = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingActiveInKeyWindow | NSTrackingMouseEnteredAndExited | NSTrackingInVisibleRect
               owner:self
            userInfo:nil];
    [self addTrackingArea:_area];
}
- (void)mouseEntered:(NSEvent *)event {
    _hover = YES;
    self.needsDisplay = YES;
}
- (void)mouseExited:(NSEvent *)event {
    _hover = NO;
    self.needsDisplay = YES;
}
- (void)resetCursorRects {
    if (self.enabled)
        [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}
- (void)drawRect:(NSRect)dirty {
    BOOL pressed = self.highlighted, active = self.enabled && (_hover || pressed);
    CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds);
    NSColor *fg = self.enabled ? Ink : rgb(0x787881);
    NSRect bounds = NSInsetRect(self.bounds, 1, 1);
    if (_kind == NavigationButton || _kind == ProviderButton) {
        BOOL nav = _kind == NavigationButton, compact = w < 100;
        if (_primary) {
            rounded(bounds, 10, nav ? [Blue colorWithAlphaComponent:active ? .27 : .18] : White(.09),
                    nav ? [Blue colorWithAlphaComponent:.17] : White(.04));
            if (nav)
                fg = Accent;
        } else if (active)
            rounded(bounds, 10, White(pressed ? .1 : .055), nil);
        else if (self.enabled)
            fg = rgb(0xc4c4ce);
        CGFloat x = compact ? w / 2 : 23;
        if (nav)
            symbol(self.image, NSMakePoint(x, h / 2), 15.5, fg);
        else
            providerIcon(self.tag, self.image, x, h / 2);
        if (!compact) {
            label(self.title, 44, (h - 18) / 2, w - 52, 14, fg, _primary, NO);
            if (!nav && _primary)
                glyph(@"checkmark", w - 21, h / 2, 12, Accent);
        }
        return;
    }
    BOOL plain = _kind == SidebarButton || _kind == PagerButton;
    if (plain) {
        if (!active && self.enabled)
            fg = rgb(0xc3c3cd);
        if (active)
            rounded(bounds, 8, White(pressed ? .12 : .08), nil);
    } else if (_kind == FilterButton) {
        rounded(bounds, 10,
                _primary ? [Blue colorWithAlphaComponent:active ? .25 : .15]
                : active ? Raised
                         : Panel,
                _primary ? [Blue colorWithAlphaComponent:.4] : Border);
        fg = _primary ? Accent : Muted;
    } else if (_primary && self.enabled) {
        rounded(bounds, 11, pressed ? rgb(0x155eca) : active ? rgb(0x308aff) : rgb(0x1377f2), White(.15));
        fg = NSColor.whiteColor;
    } else {
        rounded(bounds, 10, active ? rgb(0x303037) : Panel, Border);
    }
    BOOL iconOnly = !self.title.length;
    if (self.image)
        symbol(self.image, NSMakePoint(iconOnly ? w / 2 : 21, h / 2), _kind == SidebarButton ? 16 : 13, fg);
    if (!iconOnly) {
        CGFloat left = self.image ? 37 : 11;
        CGFloat trailing = _kind == ModelButton ? 32 : 8;
        label(self.title, left, (h - 17) / 2, w - left - trailing, 13, fg, _kind != PagerButton, NO);
        if (_kind == ModelButton)
            glyph(@"chevron.down", w - 18, h / 2, 10, Muted);
    }
}
@end

@implementation Sidebar
- (BOOL)isFlipped {
    return YES;
}
- (BOOL)mouseDownCanMoveWindow {
    return YES;
}
- (void)resizeSubviewsWithOldSize:(NSSize)old {
    CGFloat w = NSWidth(self.bounds);
    for (Control *b in self.subviews) {
        if (![b isKindOfClass:Control.class])
            continue;
        NSRect frame = b.frame;
        frame.origin.x = w == RailWidth ? 18 : 13;
        frame.size.width = w - 2 * frame.origin.x;
        b.frame = frame;
    }
}
- (void)drawRect:(NSRect)dirty {
    CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds);
    BOOL rail = w == RailWidth;
    // Let the system material supply the blur. Snapshots and reduced transparency use a solid base.
    if (!self.window.isVisible ||
        NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency) {
        [rgb(0x202026) setFill];
        NSRectFill(NSIntersectionRect(self.bounds, dirty));
    }
    gradient(self.bounds, 0, [rgb(0x181922) colorWithAlphaComponent:.68],
             [rgb(0x101014) colorWithAlphaComponent:.78]);
    [White(.075) setFill];
    NSRectFillUsingOperation(NSMakeRect(w - 1, 0, 1, h), NSCompositingOperationSourceOver);
    [_logo drawInRect:NSMakeRect(rail ? (w - 50) / 2 : 12, 41, 50, 50)
              fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver
              fraction:1
        respectFlipped:YES
                 hints:@{NSImageHintInterpolation : @(NSImageInterpolationHigh)}];
    if (!rail)
        label(product, 65, 56, w - 73, 14.5, Ink, YES, NO);
    [White(.085) setFill];
    NSRectFillUsingOperation(NSMakeRect(22, 395, w - 44, 1), NSCompositingOperationSourceOver);
    if (rail)
        return;
    label(@"Providers", 26, 410, 150, 13, Muted, YES, NO);
    Dashboard *d = self.dashboard;
    if (d.mode == ModelsMode || h < 646)
        return;
    if (d.mode == TrendsMode) {
        TrendState *t = d.trend;
        if (!t.history || h < 680)
            return;
        rule(22, h - 123, w - 44, 1);
        label(@"Local history", 23, h - 105, 160, 14, Ink, YES, NO);
        label(fmt(@"%@ files · %@ models", number(t.history.files), number(t.history.series.count)), 23,
              h - 79, w - 46, 12, Muted, NO, NO);
        label(t.history.firstHour ? fmt(@"Since %@", stamp(t.history.firstHour * 3600, @"MMM d, yyyy"))
                                  : @"No recorded activity",
              23, h - 57, w - 46, 12, Muted, NO, NO);
        return;
    }
    if (d.source == GeminiCLI) {
        glyph(@"terminal", 31, h - 39, 14, Muted);
        label(@"Local tokens only", 49, h - 47, 158, 13, Muted, NO, NO);
        return;
    }
    Reading readings[] = {d.stats.weekly, d.stats.shortTerm};
    BOOL detail = h >= 769;
    CGFloat y = h - (detail ? 182 : 65);
    [White(.085) setFill];
    NSRectFillUsingOperation(NSMakeRect(22, y, w - 44, 1), NSCompositingOperationSourceOver);
    if (!detail) {
        Reading sample = readings[d.five];
        label(d.five ? @"5 hours" : @"Weekly", 23, y + 21, 98, 13, Muted, NO, NO);
        label(sample.seen ? fmt(@"%@%%", pct(sample.used)) : @"—", 112, y + 21, 77, 13, Ink, YES, YES);
        return;
    }
    label(@"Quota used", 23, y + 18, 154, 14, Ink, YES, NO);
    for (int i = 0; i < 2; i++) {
        Reading r = readings[i];
        CGFloat line = y + 50 + 48 * i;
        label(i ? @"5 hours" : @"Weekly", 23, line, 88, 13, Muted, NO, NO);
        label(r.seen ? fmt(@"%@%%", pct(r.used)) : @"—", 114, line, 75, 13, Ink, YES, YES);
        meter(23, line + 24, w - 46, r.seen ? r.used : 0);
    }
    Count last = MAX(readings[0].seen, readings[1].seen);
    label(d.stats.quotaError ? @"Refresh failed"
          : last             ? fmt(@"%@ KST", stamp(last, @"MMM d, HH:mm"))
          : d.loading        ? @"Reading usage…"
                             : @"No quota samples",
          23, y + 145, w - 45, 12, d.stats.quotaError ? Amber : Muted, NO, NO);
}
@end

@implementation HeaderBar
- (BOOL)isFlipped {
    return YES;
}
- (BOOL)mouseDownCanMoveWindow {
    return YES;
}
- (void)drawRect:(NSRect)dirty {
    [Base setFill];
    NSRectFill(NSIntersectionRect(self.bounds, dirty));
    Dashboard *d = self.dashboard;
    BOOL models = d.mode == ModelsMode, resets = d.mode == ResetMode;
    rule(68, 30, 1, 19);
    NSString *title = @[
        @"Overview", @"Tokens / 1 pp", @"T3 models", @"Reset history", @"Quota analysis", @"Usage trends",
        @"Bullshit Index"
    ][d.mode];
    CGFloat x = 87;
    if (!models && d.mode != TrendsMode) {
        NSString *provider = providerTitle(d.source);
        CGFloat width =
            ceil([provider sizeWithAttributes:@{
                     NSFontAttributeName : [NSFont systemFontOfSize:21 weight:NSFontWeightSemibold]
                 }]
                     .width);
        label(provider, x, 26, width + 5, 21, Muted, YES, NO);
        glyph(@"chevron.right", x + width + 17, 40, 13, Muted);
        x += width + 34;
    }
    label(title, x, 26, 355, 21, Ink, YES, NO);
    if (models) {
        glyph(@"calendar", 37, 98, 14, Muted);
        label(d.dateRange, 56, 89, 464, 14, Muted, NO, NO);
        label(@"All providers", 620, 89, 295, 13, Muted, NO, YES);
    } else {
        rounded(NSMakeRect(27.5, 80.5, 133, 34), 10, Panel, Border);
        label(d.dateRange, 177, 89, 352, 13, Muted, NO, NO);
        if (d.mode == CurveMode || (resets && d.source != Codex))
            label(@"All models", 588, 89, 201, 13, Muted, NO, YES);
        if (resets && d.source == Codex) {
            ScanStats stats = d.stats;
            NSString *summary = stats.creditTime ? fmt(@"%lld banked %@   ·   %@ KST", stats.credits,
                                                       stats.credits == 1 ? @"reset" : @"resets",
                                                       stamp(stats.creditTime, @"MMM d, HH:mm"))
                                                 : @"Reset balance unavailable";
            label(summary, 414, 31, 310, 12, Muted, NO, YES);
        }
    }
}
@end

enum { PlotX = 100, Step = 31, PlotWidth = Step * 24, FloorY = 379, PlotHeight = 106 };

typedef struct {
    NSPoint position;
    Count ms, tokens;
    double remaining;
} TracePoint;
enum { RemainingHover = 110 };
static NSData *quotaTrace(Curve cycle, NSData *account) {
    const Hour *rows = account.bytes;
    NSMutableData *trace = [NSMutableData data];
    Count sum = 0;
    for (int i = cycle.firstIndex; i <= cycle.lastIndex; i++) {
        Hour r = rows[i];
        if (!r.total || r.flags & Reset)
            continue;
        Count start = sum + r.prefix;
        sum += r.total;
        if (!matched(r))
            continue;
        for (int end = 0; end < 2; end++) {
            Count n = start + (end ? matched(r) : 0);
            double used = end ? r.last : r.first;
            Count ms = end ? r.endMS : r.startMS;
            TracePoint point = {.position = NSMakePoint(98 + 790. * n / cycle.total, 294 + .99 * used),
                                .tokens = n,
                                .ms = ms ?: (r.hour + end) * 3600000,
                                .remaining = 100 - used};
            [trace appendBytes:&point length:sizeof point];
        }
    }
    return trace;
}
static int nearestReading(NSData *trace, NSPoint cursor) {
    const TracePoint *a = trace.bytes;
    CGFloat best = CGFLOAT_MAX;
    int hit = -1;
    for (int i = 0; i < (int)(trace.length / sizeof(TracePoint)); i += 2) {
        // Never create a point inside an unobserved interval.
        if (cursor.x < a[i].position.x - 6 || cursor.x > a[i + 1].position.x + 6)
            continue;
        for (int k = i; k < i + 2; k++) {
            CGFloat dx = fabs(a[k].position.x - cursor.x);
            CGFloat distance = dx + .01 * fabs(a[k].position.y - cursor.y);
            if (distance < best) {
                best = distance;
                hit = k;
            }
        }
    }
    return hit < 0 ? -1 : RemainingHover + hit;
}
static NSString *scenarioLabel(Range r) {
    if (!isfinite(r.low))
        return @"Insufficient change";
    return fmt(@"%@ to %@", deltaLabel(r.low), isinf(r.high) ? @"unbounded" : deltaLabel(r.high));
}

@implementation Dashboard {
    NSData *trace;
    BOOL rightChart;
    Hour slots[24], latest;
    ActivePage active;
    Count start, end, total, t3, uncached, output, peak;
    double maxChange, rolling[24];
    Pool current, history;
    int hover, stepCount;
    QuotaStep columns[100];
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
// Idle intervals collapse to a boundary. Keep the timestamp visible where labels fit.
- (NSRect)resetBadge:(int)i {
    CGFloat step = (CGFloat)PlotWidth / active.count;
    CGFloat x = PlotX + i * step;
    CGFloat room = Width - 52 - x;
    for (int next = i + 1; next < active.count; next++) {
        if (!active.markers[next].at)
            continue;
        room = (next - i) * step - 5;
        break;
    }
    CGFloat width = _source == Codex && room >= 220 && active.markers[i].estimated ? 220
                    : room >= 102                                                  ? 102
                    : room >= 65                                                   ? 65
                                                                                   : 20;
    return NSMakeRect(x - 10, 251, width, 19);
}
- (int)markerAt:(NSPoint)p {
    if (_mode == RateMode)
        for (int k = 0; k < active.count; k++) {
            if (!active.markers[k].at)
                continue;
            NSRect rect = [self resetBadge:k];
            if (NSPointInRect(p, rect) ||
                (fabs(p.x - rect.origin.x - 10) < 4 && p.y >= 270 && p.y < FloorY + 4))
                return k;
        }
    return -1;
}
- (void)resetCursorRects {
    if (_mode == TrendsMode)
        [self trendCursors];
    if (_mode == IndexMode)
        [self scoreCursors];
    if (_mode == RateMode)
        for (int i = 0; i < active.count; i++)
            if (active.markers[i].at) {
                NSRect r = [self resetBadge:i];
                r.origin.y -= BodyTop;
                [self addCursorRect:r cursor:NSCursor.pointingHandCursor];
            }
}
- (void)mouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    p.y += BodyTop;
    if (_mode == TrendsMode) {
        [self trendClick:p];
        return;
    }
    if (_mode == IndexMode) {
        [self scoreClick:p];
        return;
    }
    int index = [self markerAt:p];
    if (index >= 0 && _openReset)
        _openReset(active.markers[index].at);
    else
        [super mouseDown:event];
}
- (void)trackCurve:(NSPoint)p {
    int target = -1;
    BOOL right = NO;
    if (NSPointInRect(p, NSMakeRect(92, 285, 802, 118)))
        target = nearestReading(trace, p);
    for (int j = 0; j < 2; j++) {
        CGFloat x = 45 + 451 * j;
        if (NSPointInRect(p, NSMakeRect(x, 533, 400, 114))) {
            target = MIN(9, (int)((p.x - x) / 40));
            right = j == 1;
        }
    }
    if (stepCount && NSPointInRect(p, NSMakeRect(98, 725, 790, 125)))
        target = 10 + MIN(99, (int)((p.x - 98) / 7.9));
    if (target != hover || right != rightChart) {
        rightChart = right;
        hover = target;
        self.needsDisplay = YES;
    }
}
- (void)mouseMoved:(NSEvent *)e {
    if (_mode == ModelsMode || _mode == ResetMode)
        return;
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    p.y += BodyTop;
    if (_mode == IndexMode) {
        _scorePointer = p;
        self.needsDisplay = YES;
        return;
    }
    if (_mode == TrendsMode) {
        _trend.pointer = p;
        self.needsDisplay = YES;
        return;
    }
    if (_mode == CurveMode) {
        [self trackCurve:p];
        return;
    }
    int count = _mode == RateMode ? active.count : 24;
    int i = [self markerAt:p];
    if (i < 0 && count && NSPointInRect(p, NSMakeRect(PlotX, 271, PlotWidth, 145)))
        i = MIN(count - 1, (int)((p.x - PlotX) * count / PlotWidth));
    if (i != hover) {
        hover = i;
        self.needsDisplay = YES;
    }
}
- (void)mouseExited:(NSEvent *)e {
    _trend.pointer = _scorePointer = NSZeroPoint;
    hover = -1;
    self.needsDisplay = YES;
}
- (void)update {
    if (!self.now)
        self.now = time(NULL);
    if (_mode == TrendsMode || _mode == IndexMode) {
        CGFloat height = _mode == TrendsMode ? self.trendHeight : self.scoreHeight;
        [self setFrameSize:NSMakeSize(Width, height - BodyTop)];
        [self.window invalidateCursorRectsForView:self];
        self.needsDisplay = YES;
        return;
    }
    end = self.now / 3600 + 1 - 24 * _offset;
    start = end - 24;
    BOOL keepHint = hover >= 0 && _mode == CurveMode && trace != nil;
    hover = -1;
    trace = nil;
    memset(slots, 0, sizeof slots);
    latest = (Hour){0};
    total = t3 = output = uncached = 0;
    peak = 1;
    maxChange = 1;
    for (int i = 0; i < 24; i++)
        rolling[i] = NAN;
    active = (ActivePage){0};
    if (_mode == RateMode) {
        active = activePage(_data, _account, _activeOffset, _ratesOnly);
        _activeOffset = active.page;
        if (active.count) {
            start = active.rows[0].hour;
            end = active.rows[active.count - 1].hour + 1;
        }
    }
    // Filter only the columns. Pool the full interval, including flat readings.
    if (_mode == RateMode && active.count) {
        current = poolHours(_data, start, end);
        history = poolHours(_data, start - 168, start);
    } else {
        current = history = (Pool){0};
    }
    const Hour *rows = _data.bytes;
    int n = 0;
    if (_mode == RateMode) {
        n = active.count;
        memcpy(slots, active.rows, sizeof slots);
        memcpy(rolling, active.rolling, sizeof rolling);
    } else if (_mode == UsageMode) {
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
                maxChange = MAX(maxChange, quotaChange(r));
        }
    }
    int height = _mode == ModelsMode ? 281 + RowHeight * (int)[_snapshot[@"models"] count] + 68
                                     : TableY + RowHeight * MAX(3, n) + 82;
    if (_mode == ResetMode)
        height = 816;
    if (_mode == CurveMode) {
        _cycles = quotaCurves(_account, _now);
        int count = (int)(_cycles.length / sizeof(Curve));
        if (count && _cycleIndex < 0) {
            const Curve *curves = _cycles.bytes;
            _cycleIndex = 0;
            for (int k = count - 1; k >= 0; k--)
                if (isfinite(relativeDrain(curves[k]))) {
                    _cycleIndex = count - 1 - k;
                    break;
                }
        }
        if (count)
            _cycleIndex = MIN(count - 1, _cycleIndex);
        stepCount = 0;
        memset(columns, 0, sizeof columns);
        if (count) {
            Curve c = ((const Curve *)_cycles.bytes)[count - 1 - _cycleIndex];
            trace = quotaTrace(c, _account);
            const QuotaStep *a = _steps.bytes;
            for (NSUInteger j = 0; j < _steps.length / sizeof(QuotaStep); j++) {
                QuotaStep r = a[j];
                if (!wholeStep(r) || r.from < 1000 * c.begin || r.to >= 1000 * c.end || r.used < 1 ||
                    r.used > 100)
                    continue;
                QuotaStep *col = &columns[r.used - 1];
                // Discard ambiguous repeats at one level in the same cycle.
                if (col->used) {
                    if (col->total)
                        stepCount--;
                    col->total = 0;
                } else {
                    *col = r;
                    stepCount++;
                }
            }
        }
        height = 1313 + (stepCount ? 206 : 0);
    } else
        _cycles = nil;
    [self setFrameSize:NSMakeSize(Width, height - BodyTop)];
    if (keepHint && self.window) {
        NSPoint p = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
        if (NSPointInRect(p, self.visibleRect)) {
            p.y += BodyTop;
            [self trackCurve:p];
        }
    }
    [self.window invalidateCursorRectsForView:self];
    self.needsDisplay = YES;
}
- (int)activePages {
    return active.pages;
}
- (NSString *)dateRange {
    if (_mode == TrendsMode)
        return self.trendRange;
    if (_mode == IndexMode)
        return self.scoreRange;
    if (_mode == ModelsMode)
        return _snapshot.count ? fmt(@"%@ – %@", _snapshot[@"since"], _snapshot[@"until"])
                               : @"T3 Code snapshot";
    if (_mode == CurveMode) {
        int n = (int)(_cycles.length / sizeof(Curve));
        if (!n)
            return @"No completed hours";
        Curve c = ((const Curve *)_cycles.bytes)[n - 1 - _cycleIndex];
        return fmt(@"%@ – %@  KST", stamp(c.begin, @"MMM d, HH:mm"), stamp(c.end, @"MMM d, HH:mm"));
    }
    if (_mode == ResetMode) {
        NSInteger count = boundaries(_account).length / sizeof(Boundary);
        return count ? fmt(@"Reset %ld of %ld  ·  KST", (long)count - _resetIndex, (long)count)
                     : @"Reset history  ·  KST";
    }
    if (_mode == RateMode && !active.count)
        return @"Active hours  ·  KST";
    return fmt(@"%@ – %@  KST", stamp(start * 3600, @"MMM d, HH:mm"),
               stamp(MIN(end * 3600, self.now), @"MMM d, HH:mm"));
}
- (void)metrics:(NSArray *)names values:(NSArray *)values details:(NSArray *)details {
    NSArray *icons = _mode == ModelsMode
                         ? @[ @"square.stack.3d.up", @"cube", @"externaldrive", @"arrow.up.right" ]
                     : _mode == RateMode
                         ? @[ @"chart.bar", @"calendar", @"arrow.up.arrow.down", @"gauge" ]
                         : @[
                               @"square.stack.3d.up",
                               _source == Gemini || _source == GeminiCLI ? @"externaldrive" : @"terminal",
                               @"arrow.down.left", _source == GeminiCLI ? @"arrow.up.right" : @"gauge"
                           ];
    for (int i = 0; i < 4; i++) {
        CGFloat x = 27 + 226 * i;
        panel(NSMakeRect(x, 83, 212, 112));
        glyph(icons[i], x + 184, 109, 14, i == 0 ? Accent : Muted);
        label(names[i], x + 17, 100, 155, 13, Muted, NO, NO);
        label(_data || _mode == ModelsMode ? values[i] : @"…", x + 16, 120, 184,
              [values[i] length] > 8 ? 23 : 28, Ink, YES, NO);
        label(details[i], x + 17, 162, 183, 12, Muted, NO, NO);
    }
}
- (void)drawSummary {
    Reading reading = _five ? _stats.shortTerm : _stats.weekly;
    NSString *info =
        reading.reset ? fmt(@"Reset  %@", stamp(reading.reset, @"MMM d, HH:mm")) : @"Reset unavailable";
    NSString *usage = reading.seen ? fmt(@"%@%%", pct(reading.used)) : @"—";
    if (_source == GeminiCLI) {
        [self metrics:@[ @"Total tokens", @"Cached input", @"Uncached input", @"Output & other" ]
               values:@[
                   shortNumber(total), shortNumber(total - uncached - output), shortNumber(uncached),
                   shortNumber(output)
               ]
              details:@[ @"Gemini CLI", @"Cache reads", @"Local logs", @"Includes reasoning" ]];
        return;
    }
    [self metrics:@[
        @"Total tokens", _source == Gemini ? @"Cached input" : @"T3 Code tokens",
        _source == Claude ? @"Input incl. writes" : @"Uncached input",
        _five ? @"5-hour quota used" : @"Weekly quota used"
    ]
           values:@[
               shortNumber(total), shortNumber(_source == Gemini ? total - uncached - output : t3),
               shortNumber(uncached), usage
           ]
          details:@[
              _source == Gemini ? @"T3 Antigravity cache"
                                : fmt(@"%@ cached", shortNumber(total - uncached - output)),
              _source == Gemini ? @"Cache reads"
              : total           ? fmt(@"%.1f%% of total", 100. * t3 / total)
                                : @"No activity",
              fmt(@"%@ output", shortNumber(output)), info
          ]];
    if (reading.seen) {
        meter(835, 136, 62, reading.used);
    }
}
- (void)drawGraph {
    BOOL rates = _mode == RateMode;
    double reference = pooledRate(history);
    int count = rates ? active.count : 24;
    panel(NSMakeRect(27, 212, 890, 216));
    label(rates ? fmt(_ratesOnly ? @"Tokens / 1 pp  ·  %d measured %@" : @"Tokens / 1 pp  ·  %d active %@",
                      count, count == 1 ? @"hour" : @"hours")
                : @"Hourly usage",
          46, 228, 336, 17, Ink, YES, NO);
    if (rates) {
        rounded(NSMakeRect(408, 234, 13, 9), 3, Blue, nil);
        label(@"Hourly", 427, 230, 62, 13, Muted, NO, NO);
        rounded(NSMakeRect(492, 234, 13, 9), 3, Amber, nil);
        label(@"Below reference", 511, 230, 120, 13, Muted, NO, NO);
        label(@"– –  Prior 7 days", 641, 230, 138, 13, Muted, NO, NO);
        glyph(@"arrow.counterclockwise", 827, 238, 12, Violet);
        label(@"Reset", 842, 230, 61, 13, Violet, NO, NO);
    } else {
        rounded(NSMakeRect(599, 234, 14, 9), 3, Blue, nil);
        label(@"Tokens", 620, 230, 68, 13, Muted, NO, NO);
        if (_source != GeminiCLI) {
            [Amber setFill];
            NSRectFill(NSMakeRect(695, 238, 18, 2));
            point(704, 239, 3.5, Amber);
            label(@"Quota change (pp)", 722, 230, 176, 13, Muted, NO, NO);
        } else
            label(@"Gemini CLI  ·  tokens only", 694, 230, 203, 13, Muted, NO, YES);
    }
    if (!count) {
        label(_data
                  ? _ratesOnly
                        ? @"No measured rates. Clear Rates only to include hours with incomplete readings."
                        : @"No local token activity for this selection."
                  : @"Reading usage…",
              46, 306, 675, 14, Muted, NO, NO);
        return;
    }
    double top = peak;
    if (rates) {
        top = isfinite(reference) ? reference : 1;
        for (int i = 0; i < count; i++)
            top = fmax(top, perPoint(slots[i]));
    }
    double scale = pow(10, floor(log10(top))), axis = ceil(top / scale * 2) * scale / 2;
    for (int j = 0; j < 3; j++) {
        int y = FloorY - PlotHeight * j / 2;
        rule(PlotX, y, PlotWidth, 1);
        label(shortNumber(llround(axis * j / 2)), 29, y - 7, 61, 11, Muted, NO, YES);
        if (!rates && _source != GeminiCLI)
            label(fmt(@"%g", maxChange * j / 2), PlotX + PlotWidth + 11, y - 7, 53, 11, Muted, NO, NO);
    }
    NSBezierPath *path = [NSBezierPath bezierPath];
    BOOL join = NO;
    CGFloat step = (CGFloat)PlotWidth / count, bar = MIN(32, step * .61);
    for (int i = 0; i < count; i++) {
        CGFloat x = PlotX + (i + .5) * step;
        Hour r = slots[i];
        if (i == hover)
            rounded(NSMakeRect(x - step / 2 + 1, 267, step - 2, 118), 6, White(.055), nil);
        double value = rates ? perPoint(r) : r.total;
        if (value > 0 && isfinite(value)) {
            CGFloat height = MAX(2, PlotHeight * value / axis);
            BOOL low = rates && value < reference;
            gradient(NSMakeRect(x - bar / 2, FloorY - height, bar, height), MIN(4.5, height / 2),
                     low          ? Amber
                     : i == hover ? rgb(0x92caff)
                                  : rgb(0x55a6ff),
                     low ? rgb(0xe68539) : rgb(0x2670ea));
        } else if (rates)
            label(@"—", x - 6, 359, 20, 12, Muted, NO, NO);
        Count hour = rates ? r.hour : start + i;
        label(fmt(@"%02lld", (hour + 9) % 24), x - 7, 389, 22, 11.5, i == hover ? Ink : Muted, NO, NO);
        if (!i || (hour + 9) / 24 != ((rates ? slots[i - 1].hour : hour - 1) + 9) / 24)
            label(stamp(hour * 3600, @"MM/dd"), x - 14, 403, 36, 10, Muted, NO, NO);
        if (rates || _source == GeminiCLI || !valid(r) || !r.hour) {
            join = NO;
            continue;
        }
        NSPoint p = NSMakePoint(x, FloorY - PlotHeight * quotaChange(r) / maxChange);
        if (join && !(r.flags & Partial))
            [path lineToPoint:p];
        else
            [path moveToPoint:p];
        join = YES;
    }
    if (rates) {
        if (isfinite(reference)) {
            CGFloat y = FloorY - PlotHeight * reference / axis;
            NSBezierPath *line = [NSBezierPath bezierPath];
            [line moveToPoint:NSMakePoint(PlotX, y)];
            [line lineToPoint:NSMakePoint(PlotX + PlotWidth, y)];
            [line setLineDash:(CGFloat[]){6, 4} count:2 phase:0];
            [rgb(0xbfc0ce) setStroke];
            line.lineWidth = 1.4;
            [line stroke];
        }
        for (int i = 0; i < count; i++) {
            if (!active.markers[i].at)
                continue;
            CGFloat x = PlotX + i * step;
            NSBezierPath *line = [NSBezierPath bezierPath];
            [line moveToPoint:NSMakePoint(x, 273)];
            [line lineToPoint:NSMakePoint(x, FloorY + 4)];
            [line setLineDash:(CGFloat[]){4, 3} count:2 phase:0];
            [Violet setStroke];
            line.lineWidth = 1.6;
            [line stroke];
            NSRect badge = [self resetBadge:i];
            rounded(badge, 7, i == hover ? rgb(0x514371) : rgb(0x39304f), nil);
            glyph(@"arrow.counterclockwise", x, 260, 11, Violet);
            if (NSWidth(badge) > 20) {
                Boundary b = active.markers[i];
                NSString *when = stamp(b.at, NSWidth(badge) > 80 ? @"MM/dd HH:mm" : @"HH:mm");
                NSString *text = active.resetCounts[i] > 1 ? fmt(@"%d resets", active.resetCounts[i])
                                                           : fmt(@"%@%@", b.estimated ? @"~" : @"", when);
                if (NSWidth(badge) > 200 && active.resetCounts[i] == 1)
                    text = fmt(@"%@  ·  %@", text, originTitle(b.origin));
                label(text, x + 10, 253, NSWidth(badge) - 20, 10.5, Violet, YES, NO);
            }
        }
    } else if (_source != GeminiCLI) {
        path.lineWidth = 2.2;
        path.lineJoinStyle = NSLineJoinStyleRound;
        [Amber setStroke];
        [path stroke];
        for (int i = 0; i < count; i++) {
            Hour r = slots[i];
            if (!valid(r) || !r.hour)
                continue;
            CGFloat x = PlotX + (i + .5) * step, y = FloorY - PlotHeight * quotaChange(r) / maxChange;
            point(x, y, 5, Panel);
            point(x, y, 3.4, Amber);
        }
    }
    if (hover >= 0 && hover < count) {
        Hour r = slots[hover];
        CGFloat center = PlotX + (hover + .5) * step;
        BOOL reset = rates && active.markers[hover].at;
        CGFloat w = reset ? 330 : 228;
        CGFloat x = center < 480 ? center + 19 : center - 19 - w;
        rounded(NSMakeRect(x, 267, w, reset ? 112 : 88), 11, rgb(0x28282f), rgb(0x464650));
        label(stamp((rates ? r.hour : start + hover) * 3600, @"MMM d, HH:mm 'KST'"), x + 14, 278, w - 25,
              12, Ink, YES, NO);
        NSString *value = r.hour ? (r.total ? fmt(@"%@ tokens", number(r.total)) : @"Quota sample only")
                                 : @"No activity recorded";
        if (rates)
            value = isfinite(perPoint(r)) ? fmt(@"%@ tokens / pp", rateNumber(perPoint(r), NO))
                    : matched(r)          ? @"No quota change"
                                          : @"No comparable readings";
        label(value, x + 14, 301, w - 25, 13, Accent, YES, NO);
        NSString *detail = _source == GeminiCLI && r.hour ? fmt(@"%@ output", number(r.output))
                           : r.hour && valid(r)           ? fmt(@"Quota change   +%g pp", quotaChange(r))
                                                          : @"No comparable samples";
        if (rates)
            detail = isfinite(rolling[hover]) ? fmt(@"3h pooled    %@ / pp", rateLabel(rolling[hover]))
                                              : fmt(@"%@ matched tokens", number(matched(r)));
        label(detail, x + 14, 325, w - 25, 12, rates ? Muted : Amber, NO, NO);
        if (reset) {
            Boundary b = active.markers[hover];
            NSString *tag = active.resetCounts[hover] > 1
                                ? fmt(@"%d resets · last", active.resetCounts[hover])
                            : b.estimated ? @"Reset observed"
                                          : @"Scheduled reset";
            if (_source == Codex && b.estimated && active.resetCounts[hover] == 1)
                tag = b.origin == OriginUnknown ? @"Unknown source" : originTitle(b.origin);
            label(fmt(@"%@   %@", tag, stamp(b.at, @"MMM d, HH:mm")), x + 14, 349, w - 23, 12, Violet, YES,
                  NO);
        }
    }
}
- (void)drawRates {
    double rate = pooledRate(current), reference = pooledRate(history);
    double diff = 100 * (rate / reference - 1);
    NSArray *names = @[ @"Pooled tokens / 1 pp", @"Prior 7 days", @"vs. prior 7 days", @"Observed change" ];
    NSArray *values = @[
        rateLabel(rate), rateLabel(reference), deltaLabel(diff),
        current.hours ? fmt(@"+%g pp", current.points) : @"—"
    ];
    NSArray *details = @[
        fmt(@"%@ eligible tokens", shortNumber(current.tokens)),
        fmt(@"%d hours  ·  %g pp", history.hours, history.points),
        !isfinite(diff) ? @"Insufficient data"
        : diff < 0      ? @"Fewer tokens per point"
        : diff > 0      ? @"More tokens per point"
                        : @"Same rate",
        fmt(@"%d eligible %@ in range", current.hours, current.hours == 1 ? @"hour" : @"hours")
    ];
    [self metrics:names values:values details:details];
    [self drawGraph];
}
- (void)drawModels {
    NSArray *models = _snapshot[@"models"];
    Count totalTokens = 0, cached = 0, generated = 0;
    NSMutableSet *providers = [NSMutableSet set];
    for (NSDictionary *row in models) {
        totalTokens += [row[@"total"] longLongValue];
        cached += [row[@"cached"] longLongValue];
        generated += [row[@"output"] longLongValue];
        [providers addObject:row[@"provider"]];
    }
    if (!models.count) {
        label(@"No T3 Code snapshot available", 28, 103, 860, 19, Ink, YES, NO);
        label(@"Open Usage in T3 Code to populate its local usage summary, then refresh this view.", 28,
              142, 860, 14, Muted, NO, NO);
        return;
    }
    [self metrics:@[ @"Total tokens", @"Models", @"Cached input", @"Output" ]
           values:@[
               shortNumber(totalTokens), number(models.count), shortNumber(cached), shortNumber(generated)
           ]
          details:@[
              @"T3 Code snapshot", fmt(@"%lu providers", (unsigned long)providers.count),
              fmt(@"%.1f%% of total", 100. * cached / totalTokens),
              fmt(@"%.1f%% of total", 100. * generated / totalTokens)
          ]];
    label(@"Usage by model", 28, 217, 260, 17, Ink, YES, NO);
    label(fmt(@"Snapshot   %@", _snapshot[@"displayTime"] ?: _snapshot[@"readAt"]), 458, 220, 454, 12,
          Muted, NO, YES);
    NSArray *titles =
        @[ @"Provider", @"Model", @"Token share", @"Total tokens", @"Cached input", @"Output" ];
    int left[] = {39, 161, 407, 588, 706, 812}, width[] = {115, 235, 165, 108, 100, 94};
    rounded(NSMakeRect(27, 251, 890, 30), 9, Raised, nil);
    for (int i = 0; i < 6; i++)
        label(titles[i], left[i], 258, width[i], 12, Muted, YES, i >= 3);
    int y = 281;
    for (NSDictionary *row in models) {
        Count n = [row[@"total"] longLongValue];
        double share = (double)n / totalTokens;
        NSString *provider = row[@"provider"];
        NSString *name =
            @{@"claude" : @"Claude Code",
              @"codex" : providerTitle(Codex),
              @"antigravity" : @"Antigravity"}[provider]
                ?: provider;
        NSColor *color = [provider isEqual:@"claude"]  ? Amber
                         : [provider isEqual:@"codex"] ? Accent
                                                       : Violet;
        label(name, left[0], y + 10, width[0], 13, color, YES, NO);
        label(row[@"model"], left[1], y + 10, width[1], 13, Ink, YES, NO);
        rounded(NSMakeRect(left[2], y + 15, 100, 7), 3, Border, nil);
        rounded(NSMakeRect(left[2], y + 15, MAX(1, 100 * share), 7), 3, color, nil);
        label(share < 0.001 ? @"<0.1%" : fmt(@"%.1f%%", 100 * share), 513, y + 10, 48, 12, Muted, NO, YES);
        label(number(n), left[3], y + 10, width[3], 12, Ink, YES, YES);
        label(number([row[@"cached"] longLongValue]), left[4], y + 10, width[4], 12, Muted, NO, YES);
        label(number([row[@"output"] longLongValue]), left[5], y + 10, width[5], 12, Muted, NO, YES);
        rule(28, y + RowHeight - 1, 888, 1);
        y += RowHeight;
    }
    label(@"Snapshot totals are separate from live logs. Export CSV includes daily totals for each "
          @"provider and model.",
          28, y + 16, 886, 12, Muted, NO, NO);
}

// A missing column has no continuous pair of readings for that particular step.
- (void)drawSteps {
    panel(NSMakeRect(27, 674, 890, 190));
    label(@"Tokens between 1 pp changes", 45, 689, 375, 16, Ink, YES, NO);
    NSString *hint = fmt(@"%d observed steps   ·   Blank columns lack complete intervals", stepCount);
    label(hint, 351, 691, 545, 12, Muted, NO, YES);
    Count top = 1;
    for (int i = 0; i < 100; i++)
        top = MAX(top, columns[i].total);
    label(shortNumber(top), 33, 725, 57, 11, Muted, NO, YES);
    label(@"0", 36, 817, 54, 11, Muted, NO, YES);
    rule(98, 732, 790, 1);
    rule(98, 824, 790, 1);
    for (int i = 0; i <= 100; i += 10) {
        CGFloat x = 98 + 7.9 * i;
        if (i == 50)
            rule(x, 732, 1, 92);
        label(fmt(@"%d%%", i), x - 23, 832, 37, 11, Muted, NO, YES);
    }
    for (int i = 0; i < 100; i++) {
        CGFloat x = 98 + i * 7.9;
        if (hover == 10 + i || hover == i / 10)
            rounded(NSMakeRect(x, 732, 7.9, 92), 0, White(.09), nil);
        if (!columns[i].total)
            continue;
        CGFloat h = MAX(2, 92. * columns[i].total / top);
        rounded(NSMakeRect(x + 1, 824 - h, 5.9, h), MIN(2, h / 2),
                hover == 10 + i ? Ink
                : i < 50        ? Accent
                                : Violet,
                nil);
    }
}

- (void)showHintAt:(NSPoint)anchor
             title:(NSString *)title
             value:(NSString *)value
            detail:(NSString *)detail
              tint:(NSColor *)color {
    CGFloat w = 242, h = 83;
    CGFloat x = anchor.x < Width / 2 ? anchor.x + 17 : anchor.x - 17 - w;
    NSRect visible = self.visibleRect;
    CGFloat y =
        MAX(NSMinY(visible) + BodyTop + 5, MIN(NSMaxY(visible) + BodyTop - h - 5, anchor.y - h / 2));
    NSRect rect = NSMakeRect(round(x), round(y), w, h);
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowBlurRadius = 9;
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:.45];
    shadow.shadowOffset = NSMakeSize(0, -2);
    [shadow set];
    rounded(rect, 11, rgb(0x25252d), rgb(0x494952));
    [NSGraphicsContext restoreGraphicsState];
    label(title, x + 14, y + 10, w - 25, 12, Ink, YES, NO);
    label(value, x + 14, y + 31, w - 25, 14, color, YES, NO);
    label(detail, x + 14, y + 55, w - 25, 12, Muted, NO, NO);
}
- (void)drawCurveHint:(Curve)c {
    if (hover < 0)
        return;
    if (hover >= RemainingHover) {
        NSUInteger index = hover - RemainingHover;
        if (index >= trace.length / sizeof(TracePoint))
            return;
        TracePoint p = ((const TracePoint *)trace.bytes)[index];
        NSBezierPath *guide = [NSBezierPath bezierPath];
        [guide moveToPoint:NSMakePoint(p.position.x, 294)];
        [guide lineToPoint:NSMakePoint(p.position.x, 393)];
        [guide setLineDash:(CGFloat[]){3, 3} count:2 phase:0];
        [[Accent colorWithAlphaComponent:.6] setStroke];
        [guide stroke];
        point(p.position.x, p.position.y, 9, [Accent colorWithAlphaComponent:.2]);
        point(p.position.x, p.position.y, 5.5, Ink);
        point(p.position.x, p.position.y, 3.8, Blue);
        [self showHintAt:p.position
                   title:stamp(p.ms / 1000, @"MMM d, HH:mm:ss 'KST'")
                   value:fmt(@"%@%% remaining   ·   %@%% used", pct(p.remaining), pct(100 - p.remaining))
                  detail:fmt(@"%@ local tokens", number(p.tokens))
                    tint:Accent];
    } else if (hover >= 10) {
        int i = hover - 10;
        QuotaStep step = columns[i];
        NSString *when = step.total ? fmt(@"%@ – %@ KST", stamp(step.from / 1000, @"MMM d, HH:mm"),
                                          stamp(step.to / 1000, @"MMM d, HH:mm"))
                                    : @"No consecutive thresholds";
        [self showHintAt:NSMakePoint(98 + 7.9 * (i + .5), 779)
                   title:fmt(@"%d%% → %d%% used", i, i + 1)
                   value:step.total ? fmt(@"%@ tokens", number(step.total)) : @"No complete interval"
                  detail:when
                    tint:i < 50 ? Accent : Violet];
    } else {
        Band b = c.bands[hover];
        NSString *value = @"No eligible hours";
        if (b.total)
            value = rightChart ? fmt(@"%.6f pp / 1M", drain(b))
                    : b.points ? fmt(@"%@ tokens / pp", rateNumber(efficiency(b), NO))
                               : @"No measured change";
        [self showHintAt:NSMakePoint(65 + 40 * hover + 451 * rightChart, 574)
                   title:fmt(@"%d–%d%% used   ·   %d h", 10 * hover, 10 * hover + 10, b.hours)
                   value:value
                  detail:b.total ? fmt(@"%@ tokens   ·   %g pp", shortNumber(b.total), b.points)
                                 : @"No comparable readings"
                    tint:hover < 5 ? Accent : Violet];
    }
}

- (void)drawChecks:(Curve)c {
    const Curve *all = _cycles.bytes;
    int n = (int)(_cycles.length / sizeof(Curve)), comparable = 0;
    for (int i = 0; i < n; i++)
        if (isfinite(relativeDrain(all[i])))
            comparable++;
    Band a = c.halves[0], b = c.halves[1];
    panel(NSMakeRect(27, 674, 890, 197));
    label(@"Measurement checks", 45, 688, 360, 16, Ink, YES, NO);
    label(fmt(@"%d of %d cycles with a change in both halves", comparable, n), 390, 690, 506, 12, Muted, NO,
          YES);
    double noDips = contrast(c.noDips[0], c.noDips[1]);
    double noPartial = contrast(c.noPartial[0], c.noPartial[1]);
    Range bounds = curveScenario(c);
    NSArray *keys = @[
        @"Matched / local tokens", @"Continuous runs by half", @"Hours with dips by half",
        @"Excluding partial hours", @"Excluding hours with dips", @"Excluding cached reads"
    ];
    NSArray *values = @[
        fmt(@"%@ / %@", shortNumber(a.total + b.total), shortNumber(c.total)),
        fmt(@"%d / %d", a.runs, b.runs), fmt(@"%d / %d", a.dips, b.dips), deltaLabel(noPartial),
        deltaLabel(noDips), deltaLabel(uncachedContrast(c))
    ];
    for (int i = 0; i < 6; i++) {
        CGFloat x = i < 3 ? 45 : 488, y = 717 + 22 * (i % 3);
        label(keys[i], x, y, 225, 12, Muted, NO, NO);
        label(values[i], x + 207, y, 197, 12, Ink, YES, YES);
    }
    rule(45, 789, 850, 1);
    label(@"Rounding scenario   ·   ±0.5 pp per endpoint", 45, 800, 385, 13, Muted, YES, NO);
    label(scenarioLabel(bounds), 420, 800, 477, 13, bounds.low <= 0 && bounds.high >= 0 ? Amber : Ink, YES,
          YES);
    label(@"Shared endpoints cancel within each run. The range assumes fixed band assignments and excludes "
          @"sampling error.",
          45, 823, 855, 12, Muted, NO, NO);
    label(@"Changes compare pp per million tokens after 50% with the earlier rate. A dash indicates "
          @"insufficient data.",
          45, 843, 855, 12, Muted, NO, NO);
}

- (void)drawCurve {
    int count = (int)(_cycles.length / sizeof(Curve));
    if (!count) {
        label(_account ? @"No completed activity for this quota window." : @"Reading quota history…", 28,
              100, 880, 16, Muted, YES, NO);
        return;
    }
    Curve c = ((const Curve *)_cycles.bytes)[count - 1 - _cycleIndex];
    double change = relativeDrain(c);
    Range scenario = curveScenario(c);
    BOOL uncertain = scenario.low <= 0 && scenario.high >= 0;
    double checks[] = {contrast(c.noDips[0], c.noDips[1]), contrast(c.noPartial[0], c.noPartial[1]),
                       uncachedContrast(c)};
    for (int i = 0; i < 3; i++)
        if (!isfinite(checks[i]) || checks[i] * change <= 0)
            uncertain = YES;
    const Hour *rows = _account.bytes;
    double lo = 101, hi = -1;
    for (int i = c.firstIndex; i <= c.lastIndex; i++) {
        Hour h = rows[i];
        if (h.first < 0 || h.flags & Reset)
            continue;
        lo = fmin(lo, fmin(h.first, h.last));
        hi = fmax(hi, fmax(h.first, h.last));
    }
    label(fmt(@"Cycle %d of %d   ·   %@", count - _cycleIndex, count, c.current ? @"Latest" : @"Past"), 28,
          84, 415, 16, Ink, YES, NO);
    NSString *coverage = hi >= 0 ? fmt(@"Observed usage   %@–%@%%", pct(lo), pct(hi)) : @"No quota samples";
    label(fmt(@"%@   ·   %d crossing 50%%   ·   %d ineligible", coverage, c.crossed, c.skipped), 335, 87,
          581, 12, Muted, NO, YES);
    for (int i = 0; i < 3; i++) {
        CGFloat x = 27 + 301 * i;
        panel(NSMakeRect(x, 119, 288, 107));
        if (i < 2) {
            Band b = c.halves[i];
            label(i ? @"50–100% used" : @"0–50% used", x + 17, 133, 226, 13, Muted, YES, NO);
            label(b.total ? fmt(@"%.4f pp / 1M", drain(b)) : @"—", x + 17, 154, 255, 22,
                  i ? Violet : Accent, YES, NO);
            label(b.total ? fmt(@"%@ tokens / pp   ·   %d h   ·   %g pp", rateLabel(efficiency(b)), b.hours,
                                b.points)
                          : @"No eligible hours",
                  x + 17, 191, 261, 12, Muted, NO, NO);
        } else {
            label(@"Observed drain after 50%", x + 17, 133, 249, 13, Muted, YES, NO);
            label(deltaLabel(change), x + 17, 154, 248, 22, Ink, YES, NO);
            label(!isfinite(change) ? @"Both halves need a positive change"
                  : uncertain       ? @"Inconclusive · See checks below"
                  : change < 0      ? @"Less quota per million tokens"
                  : change > 0      ? @"More quota per million tokens"
                                    : @"Equal quota per million tokens",
                  x + 17, 191, 265, 12, Muted, NO, NO);
        }
    }
    panel(NSMakeRect(27, 242, 890, 195));
    label(@"Remaining quota", 45, 256, 340, 16, Ink, YES, NO);
    label(fmt(@"Cumulative local tokens   ·   %@", shortNumber(c.total)), 420, 258, 476, 13, Muted, NO,
          YES);
    const int left = 98, width = 790, bottom = 393, height = 99;
    for (int i = 0; i < 3; i++) {
        int y = bottom - height * i / 2;
        rule(left, y, width, 1);
        label(fmt(@"%d%%", i * 50), 35, y - 7, 51, 11, Muted, NO, YES);
    }
    for (int j = 0; j <= 4; j++) {
        CGFloat x = left + width * j / 4.;
        label(shortNumber(llround(c.total * j / 4.)), x - 49, 404, 58, 11, Muted, NO, YES);
    }
    NSBezierPath *curve = [NSBezierPath bezierPath];
    const TracePoint *points = trace.bytes;
    for (NSUInteger i = 0; i < trace.length / sizeof(TracePoint); i += 2) {
        [curve moveToPoint:points[i].position];
        [curve lineToPoint:points[i + 1].position];
        if (!i || points[i].ms != points[i - 1].ms)
            point(points[i].position.x, points[i].position.y, 2.25, Accent);
        point(points[i + 1].position.x, points[i + 1].position.y, 2.25, Accent);
    }
    [Accent setStroke];
    curve.lineWidth = 2;
    [curve stroke];
    int highlighted = hover >= RemainingHover ? -1 : hover >= 10 ? (hover - 10) / 10 : hover;
    for (int j = 0; j < 2; j++) {
        CGFloat x = 27 + 451 * j;
        panel(NSMakeRect(x, 453, 439, 205));
        label(j ? @"Quota used per million tokens" : @"Tokens per percentage point", x + 17, 469, 405, 16,
              Ink, YES, NO);
        NSString *description =
            j ? @"Usage band  ·  Higher means faster drain" : @"Usage band  ·  Higher means more tokens";
        label(description, x + 17, 495, 406, 12, Muted, NO, NO);
        double bandPeak = 0;
        for (int i = 0; i < 10; i++) {
            Band b = c.bands[i];
            bandPeak = fmax(bandPeak, j ? drain(b) : efficiency(b));
        }
        if (bandPeak > 0)
            label(j ? fmt(@"%.4f", bandPeak) : rateLabel(bandPeak), x + 16, 519, 75, 11, Muted, NO, NO);
        rule(x + 18, 541, 402, 1);
        rule(x + 18, 619, 402, 1);
        for (int i = 0; i < 10; i++) {
            Band b = c.bands[i];
            double v = j ? drain(b) : efficiency(b);
            CGFloat center = x + 38 + 40 * i;
            if (highlighted == i)
                rounded(NSMakeRect(center - 17, 541, 34, 78), 5, White(.09), nil);
            if (isfinite(v) && v > 0) {
                CGFloat h = MAX(2, 78 * v / bandPeak);
                gradient(NSMakeRect(center - 11, 619 - h, 22, h), MIN(4, h / 2), i < 5 ? Accent : Violet,
                         i < 5 ? rgb(0x2875e9) : rgb(0x7952df));
            } else
                label(isfinite(v) ? @"0" : @"—", center - 6, 595, 22, 12, Muted, NO, NO);
            label(fmt(@"%d%%", i * 10), center - 20, 627, 32, 11, Muted, NO, YES);
        }
    }
    if (stepCount)
        [self drawSteps];
    [self drawCurveHint:c];
    if (stepCount) {
        NSAffineTransform *offset = [NSAffineTransform transform];
        [offset translateXBy:0 yBy:206];
        [offset concat];
    }
    [self drawChecks:c];
    NSAffineTransform *tableOffset = [NSAffineTransform transform];
    [tableOffset translateXBy:0 yBy:213];
    [tableOffset concat];
    label(@"Usage bands", 28, 680, 216, 17, Ink, YES, NO);
    label(fmt(@"Completed hours   ·   %d excluded at 10%% boundaries", c.splitBands), 280, 683, 636, 12,
          Muted, NO, YES);
    NSArray *titles = @[
        @"Used", @"Hours", @"Matched tokens", @"Change", @"Tokens / 1 pp", @"pp / 1M", @"Cache %",
        @"Output %"
    ];
    int xs[] = {39, 135, 206, 347, 451, 594, 700, 808}, widths[] = {94, 58, 128, 91, 129, 92, 89, 93};
    rounded(NSMakeRect(27, 710, 890, 32), 9, Raised, nil);
    for (int k = 0; k < 8; k++)
        label(titles[k], xs[k], 718, widths[k], 12, Muted, YES, k != 0);
    for (int i = 0; i < 10; i++) {
        Band b = c.bands[i];
        NSArray *cells = @[
            fmt(@"%d–%d%%", 10 * i, 10 * i + 10), fmt(@"%d", b.hours), b.total ? number(b.total) : @"—",
            b.total ? fmt(@"%g pp", b.points) : @"—", rateNumber(efficiency(b), NO),
            b.total ? fmt(@"%.4f", drain(b)) : @"—",
            b.total ? fmt(@"%.1f%%", 100. * b.cached / b.total) : @"—",
            b.total ? fmt(@"%.2f%%", 100. * b.output / b.total) : @"—"
        ];
        int y = 742 + i * 30;
        if (highlighted == i)
            rounded(NSMakeRect(28, y, 888, 29), 5, White(.06), nil);
        for (int k = 0; k < 8; k++)
            label(cells[k], xs[k], y + 7, widths[k], 12,
                  k == 0    ? (i < 5 ? Accent : Violet)
                  : b.total ? Ink
                            : Muted,
                  k == 0 || k == 4, k != 0);
        rule(28, y + 29, 888, 1);
    }
    label(@"Each band starts at the percentage shown. Hours spanning a boundary are excluded only from "
          @"that comparison.",
          28, 1054, 890, 12, Muted, NO, NO);
    label(@"Quota is account-wide. Cache mix, model choice, other devices and rounding can affect these "
          @"observations.",
          28, 1075, 890, 12, Muted, NO, NO);
}

- (void)drawResets {
    NSData *items = boundaries(_account);
    NSUInteger n = items.length / sizeof(Boundary);
    label(@"Before and after reset", 28, 86, 500, 21, Ink, YES, NO);
    if (!n) {
        label(_account ? @"No reset recorded for this quota window." : @"Reading quota history…", 28, 134,
              850, 15, Muted, NO, NO);
        label(@"A comparison becomes available after a reset and at least one complete hour of follow-up.",
              28, 165, 870, 13, Muted, NO, NO);
        return;
    }
    Boundary b = ((const Boundary *)items.bytes)[n - 1 - MIN((NSUInteger)_resetIndex, n - 1)];
    label(fmt(@"%@  ·  %@ KST", b.estimated ? @"First observed" : @"Scheduled reset",
              stamp(b.at, @"MMM d, yyyy  HH:mm")),
          390, 91, 525, 13, Muted, NO, YES);
    if (_source == Codex) {
        NSString *cause = originEvidence(b.origin);
        if (b.postTime && b.origin == OriginAnnouncement)
            cause = fmt(@"%@   %@ KST   ·   Timing matches. Account eligibility is unconfirmed.",
                        b.staged ? @"Staged rollout" : @"Public post", stamp(b.postTime, @"MMM d, HH:mm"));
        if (b.noManual)
            cause = fmt(@"No manual use   ·   %@", cause);
        label(cause, 28, 122, 890, 12, Violet, YES, NO);
        NSAffineTransform *offset = [NSAffineTransform transform];
        [offset translateXBy:0 yBy:26];
        [offset concat];
    }
    Comparison c = compareReset(_account, b, _five ? 5 : 24, _now);
    if (!c.hours) {
        label(@"Waiting for the first full hour after this reset.", 28, 138, 800, 15, Muted, NO, NO);
        return;
    }
    label(fmt(@"%d full %@ on each side   ·   All models   ·   %@", c.hours,
              c.hours == 1 ? @"hour" : @"hours", _five ? @"5-hour quota" : @"Weekly quota"),
          28, 122, 870, 13, Muted, NO, NO);
    double before = c.before.tokens ? c.before.points * 1e6 / c.before.tokens : NAN;
    double after = c.after.tokens ? c.after.points * 1e6 / c.after.tokens : NAN;
    double change = before > 0 && after > 0 ? (after / before - 1) * 100 : NAN;
    for (int j = 0; j < 2; j++) {
        CGFloat x = 27 + j * 450;
        panel(NSMakeRect(x, 156, 440, 152));
        label(j ? @"Quota used per million tokens" : @"Total tokens", x + 18, 172, 266, 14, Ink, YES, NO);
        double values[] = {j ? before : c.allBefore, j ? after : c.allAfter};
        double diff = j                           ? change
                      : c.allBefore && c.allAfter ? 100. * (c.allAfter / (double)c.allBefore - 1)
                                                  : NAN;
        label(deltaLabel(diff), x + 295, 170, 124, 17, Ink, YES, YES);
        for (int k = 0; k < 2; k++) {
            CGFloat y = 212 + k * 32;
            label(k ? @"After" : @"Before", x + 18, y - 3, 56, 13, Muted, NO, NO);
            rounded(NSMakeRect(x + 78, y, 215, 11), 4, Track, nil);
            double top = fmax(values[0], values[1]);
            if (top > 0 && values[k] > 0)
                rounded(NSMakeRect(x + 78, y, 215 * values[k] / top, 11), 4, k ? Blue : rgb(0x838496), nil);
            NSString *metric = @"—";
            if (isfinite(values[k]))
                metric = j ? fmt(@"%.4f pp", values[k]) : shortNumber(values[k]);
            label(metric, x + 296, y - 4, 123, 14, Ink, YES, YES);
        }
        rule(x + 18, 269, 404, 1);
        label(j ? @"Tokens / 1 pp" : @"Eligible hours", x + 18, 278, 132, 13, Muted, NO, NO);
        NSString *detail =
            j ? fmt(@"%@  →  %@", rateLabel(pooledRate(c.before)), rateLabel(pooledRate(c.after)))
              : fmt(@"%d of %d  →  %d of %d", c.before.hours, c.hours, c.after.hours, c.hours);
        label(detail, x + 152, 278, 270, 13, Ink, YES, YES);
    }
    label(@"Matched intervals", 28, 336, 400, 17, Ink, YES, NO);
    label(@"Eligible token counts only", 510, 340, 405, 12, Muted, NO, YES);
    NSArray *head = @[
        @"Window", @"Tokens before", @"Tokens after", @"Quota before", @"Quota after", @"pp / 1M before",
        @"pp / 1M after", @"Change"
    ];
    int left[] = {38, 108, 247, 380, 493, 601, 722, 830}, width[] = {64, 130, 122, 105, 98, 111, 98, 76};
    rounded(NSMakeRect(27, 370, 890, 31), 9, Raised, nil);
    for (int k = 0; k < 8; k++)
        label(head[k], left[k], 378, width[k], 12, Muted, YES, k != 0);
    int prior = 0, y = 401;
    for (NSNumber *duration in @[ @1, @3, @6, @12, @24, @48 ]) {
        Comparison r = compareReset(_account, b, duration.intValue, _now);
        if (!r.hours || r.hours == prior)
            continue;
        prior = r.hours;
        double x = r.before.tokens ? r.before.points * 1e6 / r.before.tokens : NAN,
               z = r.after.tokens ? r.after.points * 1e6 / r.after.tokens : NAN;
        NSArray *row = @[
            fmt(@"%d h", r.hours), r.before.hours ? number(r.before.tokens) : @"—",
            r.after.hours ? number(r.after.tokens) : @"—",
            r.before.hours ? fmt(@"%g pp", r.before.points) : @"—",
            r.after.hours ? fmt(@"%g pp", r.after.points) : @"—", isfinite(x) ? fmt(@"%.4f", x) : @"—",
            isfinite(z) ? fmt(@"%.4f", z) : @"—", x > 0 && z > 0 ? deltaLabel(100 * (z / x - 1)) : @"—"
        ];
        for (int k = 0; k < 8; k++)
            label(row[k], left[k], y + 11, width[k], 13, k == 7 && x > 0 && z > 0 ? Accent : Ink,
                  k == 0 || k == 7, k != 0);
        rule(28, y + 38, 888, 1);
        y += 39;
    }
    Range bounds = roundingScenario(c.before, c.after);
    label(fmt(@"%d h comparison   ·   ±0.5 pp per endpoint   ·   %@", c.hours, scenarioLabel(bounds)), 28,
          y + 15, 890, 13, bounds.low <= 0 && bounds.high >= 0 ? Amber : Muted, YES, NO);
    y += 24;
    label(@"Total tokens include all local activity. Rates exclude hours without comparable samples. A "
          @"flat reading can hide small changes.",
          28, y + 16, 890, 12, Muted, NO, NO);
    label(b.estimated ? @"Reset time is approximate. The first lower reading had a new reset schedule. The "
                        @"partial reset hour is excluded."
                      : @"The previous reset deadline fell between two samples. The comparison excludes "
                        @"partial hours and stops at adjacent resets.",
          28, y + 38, 890, 12, Muted, NO, NO);
}

- (void)drawTable {
    BOOL rates = _mode == RateMode;
    label(rates ? @"Hourly comparison" : @"Hourly breakdown", 28, 445, 240, 17, Ink, YES, NO);
    if (rates)
        label(@"1 pp = one percentage point   ·   Select a reset marker for a comparison", 307, 448, 607,
              12, Muted, NO, YES);
    else if (_source == GeminiCLI)
        label(@"Local assistant messages  ·  quota unavailable", 340, 448, 574, 12, Muted, NO, YES);
    else
        label(latest.seen ? fmt(@"Last quota sample   %@ KST", stamp(latest.seen, @"MMM d, HH:mm"))
                          : @"No quota samples",
              537, 448, 378, 12, Muted, NO, YES);
    NSArray *titles = @[
        @"Hour", @"Total tokens", _source == Claude ? @"Input + writes" : @"Uncached in", @"Output",
        _five ? @"5h used" : @"Weekly used", @"Change", @"pp / 1M", @"Sample"
    ];
    int left[] = {38, 136, 268, 378, 468, 603, 689, 793}, width[] = {97, 120, 100, 80, 119, 75, 78, 123};
    if (rates) {
        titles = @[
            @"Hour", @"Matched", @"Change", @"Tokens / 1 pp", @"3h pooled", @"vs. prior 7d", @"Cache %",
            @"Sample"
        ];
        int positions[] = {38, 135, 252, 333, 466, 589, 704, 798},
            widths[] = {95, 109, 70, 119, 110, 102, 78, 115};
        memcpy(left, positions, sizeof left);
        memcpy(width, widths, sizeof width);
    } else if (_source == GeminiCLI)
        titles = @[
            @"Hour", @"Total tokens", @"Uncached in", @"Output", @"Cached input", @"Cache %", @"Output %",
            @"Sample"
        ];
    rounded(NSMakeRect(27, 474, 890, 32), 9, Raised, nil);
    for (int i = 0; i < 8; i++)
        label(titles[i], left[i], 482, width[i], 12, Muted, YES, i > 0 && i < 7);
    int n = 0;
    for (int i = 23; i >= 0; i--) {
        Hour r = slots[i];
        if (!r.hour)
            continue;
        int y = TableY + n++ * RowHeight;
        if (i == hover)
            rounded(NSMakeRect(27, y, 890, RowHeight), 4, [Accent colorWithAlphaComponent:.07], nil);
        BOOL ok = valid(r);
        NSString *note = r.first == 100 && r.last == 100 ? @"At limit"
                         : r.flags & InvalidTokens       ? @"Invalid"
                         : r.flags & Conflict            ? @"Conflict"
                         : r.flags & Deadline            ? @"Deadline"
                         : r.flags & Mixed               ? @"Mixed"
                         : r.flags & Reset               ? @"Reset"
                         : r.flags & Gap                 ? @"Gap"
                         : r.flags & Single              ? @"One reading"
                         : r.flags & Reversal            ? @"Dip"
                         : r.flags & Partial             ? @"Partial"
                         : r.first < 0                   ? @"No quota"
                                                         : @"";
        if (rates && active.markers[i].at)
            note = active.markers[i].at < r.hour * 3600 ? @"After reset" : @"Reset";
        if (_source == GeminiCLI)
            note = @"";
        if (!r.total && r.seen)
            note = @"Quota only";
        else if (r.hour == self.now / 3600)
            note = r.flags & Single ? @"One reading"
                   : note.length    ? fmt(@"Current · %@", note)
                                    : @"Current";
        NSArray *cells = @[
            stamp(r.hour * 3600, @"MMM d, HH:mm"), number(r.total), number(r.input), number(r.output),
            r.flags & Single ? fmt(@"%@%%", pct(r.last))
            : r.first >= 0   ? fmt(@"%@ → %@%%", pct(r.first), pct(r.last))
                             : @"—",
            ok ? fmt(@"+%@ pp", pct(quotaChange(r))) : @"—",
            matched(r) ? fmt(@"%.4f", quotaChange(r) * 1e6 / matched(r)) : @"—", note
        ];
        if (!r.total && r.seen)
            cells = @[ cells[0], @"—", @"—", @"—", cells[4], cells[5], @"—", note ];
        NSString *cached = r.total ? fmt(@"%.1f%%", 100. * r.cached / r.total) : @"—";
        if (rates) {
            cached = matched(r) ? fmt(@"%.1f%%", 100. * (r.cached - r.unpairedCached) / matched(r)) : @"—";
            double rate = perPoint(r), diff = 100 * (rate / pooledRate(history) - 1);
            cells = @[
                cells[0], matched(r) ? number(matched(r)) : @"—", cells[5], rateNumber(rate, NO),
                rateNumber(rolling[i], NO), deltaLabel(diff), cached, note
            ];
            for (int k = 0; k < 8; k++)
                label(cells[k], left[k], y + 10, width[k], k == 7 ? 12 : 13,
                      k == 7 && active.markers[i].at ? Violet
                      : k == 7                       ? Muted
                      : k == 3                       ? Accent
                      : k == 5 && diff < 0           ? Amber
                                                     : Ink,
                      k == 3, k > 0 && k < 7);
        } else {
            if (_source == GeminiCLI)
                cells = @[
                    cells[0], cells[1], cells[2], cells[3], number(r.cached), cached,
                    r.total ? fmt(@"%.1f%%", 100. * r.output / r.total) : @"—", note
                ];
            for (int k = 0; k < 8; k++)
                label(cells[k], left[k], y + 10, width[k], k == 7 ? 12 : 13,
                      k == 7                                                       ? Muted
                      : k == 1                                                     ? Accent
                      : _source != GeminiCLI && k == 5 && ok && quotaChange(r) > 0 ? Amber
                                                                                   : Ink,
                      k == 1, k > 0 && k < 7);
        }
        rule(28, y + RowHeight - 1, 888, 1);
    }
    if (!n && !rates)
        label(_data ? @"No local activity for this period. Select an earlier period or another model."
                    : @"Reading usage…",
              38, TableY + 22, 690, 14, Muted, NO, NO);
    int y = TableY + MAX(n, 3) * RowHeight + 14;
    if (_source == Gemini && _stats.quotaError) {
        label(@"Antigravity quota could not be refreshed. Verify access with agy usage --json. Any "
              @"displayed reading is the last saved sample.",
              28, y, 885, 12, Amber, NO, NO);
        return;
    }
    if (_source == GeminiCLI && !_failed) {
        label(@"Gemini CLI token records are separate from Antigravity quota. Output includes reasoning "
              @"and tool tokens.",
              28, y, 895, 12, Muted, NO, NO);
        return;
    }
    if (_source == Gemini && !_failed) {
        label(@"Antigravity provides account usage. Gemini token totals use the T3 Code cache, which may "
              @"update later than the quota.",
              28, y, 890, 12, Muted, NO, NO);
        label(@"Quota samples are saved every five minutes while Gemini is selected. Gemini CLI logs are "
              @"available in the model menu.",
              28, y + 21, 890, 12, Muted, NO, NO);
        return;
    }
    if (rates && !_failed) {
        label(@"Matched tokens fall between comparable readings and include cache reads. Pooled rates "
              @"retain flat hours.",
              28, y, 890, 12, Muted, NO, NO);
        label(@"Mixed-model hours have no per-model rate. Resets and changes across gaps are excluded. "
              @"Account rounding can affect estimates.",
              28, y + 21, 890, 12, Muted, NO, NO);
        return;
    }
    label(_failed ? @"Some records could not be processed. Check file access and free disk space."
          : _source == Gemini ? @"Gemini quota comes from Antigravity. Local tokens depend on T3’s last "
                                @"cache refresh. Missing samples have no rate."
                              : @"Tokens reflect this Mac. Quota covers the account. Changes are measured "
                                @"in percentage points (pp).",
          28, y, 895, 12, _failed ? Amber : Muted, NO, NO);
    label(@"A dash indicates missing data, a reset or a change across a gap longer than 30 minutes. "
          @"Rounded readings can hide small changes.",
          28, y + 21, 895, 12, Muted, NO, NO);
}
- (void)drawRect:(NSRect)dirty {
    [Base setFill];
    NSRectFill(NSIntersectionRect(self.bounds, dirty));

    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:0 yBy:-BodyTop];
    [transform concat];
    if (_mode == TrendsMode)
        [self drawTrends];
    else if (_mode == IndexMode)
        [self drawScore];
    else if (_mode == CurveMode)
        [self drawCurve];
    else if (_mode == ResetMode)
        [self drawResets];
    else if (_mode == ModelsMode)
        [self drawModels];
    else {
        if (_mode == RateMode)
            [self drawRates];
        else {
            [self drawSummary];
            [self drawGraph];
        }
        [self drawTable];
    }
    [NSGraphicsContext restoreGraphicsState];
}
@end
