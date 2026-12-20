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
static NSString *rateLabel(double rate) {
    return isfinite(rate) ? shortNumber(llround(rate)) : @"—";
}
static NSString *deltaLabel(double delta) {
    return isfinite(delta) ? fmt(@"%+.1f%%", delta) : @"—";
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
        label(self.title, self.image ? 34 : 12, 8, NSWidth(self.bounds) - (self.image ? 40 : 15), 13, fg,
              YES, NO);
}
@end

@implementation Dashboard {
    Hour slots[24], latest;
    Count start, end, total, t3, uncached, output, peak;
    double maxChange, rolling[24];
    Pool current, history;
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
    if (_mode == ModelsMode)
        return;
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    p.y -= ToolbarHeight;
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
    for (int i = 0; i < 24; i++)
        rolling[i] = NAN;
    current = poolHours(_data, start, end);
    history = poolHours(_data, start - 168, start);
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
        rolling[r.hour - start] = rollingRate(rows, i);
        total += r.total;
        t3 += r.t3;
        output += r.output;
        uncached += r.input;
        peak = MAX(peak, r.total);
        if (valid(r))
            maxChange = MAX(maxChange, r.last - r.first);
    }
    int height = _mode == ModelsMode ? 281 + RowHeight * (int)[_snapshot[@"models"] count] + 68
                                     : TableY + RowHeight * MAX(3, n) + 82;
    [self setFrameSize:NSMakeSize(Width, ToolbarHeight + height)];
    self.needsDisplay = YES;
}
- (void)drawTitle {
    badge(NSMakeRect(27, 21, 41, 41));
    label(product, 82, 16, 458, 22, Ink, YES, NO);
    NSString *dates = _mode == ModelsMode ? (_snapshot.count ? fmt(@"%@  –  %@   %@", _snapshot[@"since"],
                                                                   _snapshot[@"until"], _snapshot[@"zone"])
                                                             : @"T3 Code usage snapshot")
                                          : fmt(@"%@  –  %@  KST", stamp(start * 3600, @"MMM d, HH:mm"),
                                                stamp(MIN(end * 3600, self.now), @"MMM d, HH:mm"));
    label(dates, 83, 46, 460, 13, Muted, NO, NO);
}
- (void)metrics:(NSArray *)names values:(NSArray *)values details:(NSArray *)details {
    rounded(NSMakeRect(27, 83, 890, 112), 13, Panel, Border);
    for (int i = 0; i < 3; i++)
        rule((int[]){258, 457, 675}[i], 102, 1, 73);
    int x[] = {48, 280, 479, 697};
    for (int i = 0; i < 4; i++) {
        label(names[i], x[i], 100, 185, 13, Muted, NO, NO);
        label(_data || _mode == ModelsMode ? values[i] : @"…", x[i] - 1, 119, 194, 29,
              i == 0   ? Mint
              : i == 3 ? Amber
                       : Ink,
              YES, NO);
        label(details[i], x[i], 161, 196, 12, Muted, NO, NO);
    }
}
- (void)drawSummary {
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
    if (_claude) {
        names = @[ @"Total tokens", @"T3 Code tokens", @"Input incl. writes", @"Output" ];
        values = @[ values[0], values[1], values[2], shortNumber(output) ];
        details = @[ details[0], details[1], @"Cache reads excluded", @"Last 7 days available" ];
    }
    [self metrics:names values:values details:details];
    if (!_claude && latest.seen) {
        rounded(NSMakeRect(786, 136, 108, 6), 3, Border, nil);
        rounded(NSMakeRect(786, 136, MIN(108, 1.08 * latest.last), 6), 3, Amber, nil);
    }
}
- (void)drawGraph {
    label(@"Hourly usage", 28, 217, 245, 17, Ink, YES, NO);
    rounded(NSMakeRect(606, 224, 17, 9), 3, Mint, nil);
    label(@"Tokens", 631, 219, 68, 13, Muted, NO, NO);
    if (!_claude) {
        [Amber setFill];
        NSRectFill(NSMakeRect(703, 228, 20, 2));
        point(713, 229, 4, Amber);
        label(@"Quota change (pp)", 732, 219, 180, 13, Muted, NO, NO);
    } else
        label(@"Claude Code  ·  tokens only", 703, 219, 214, 13, Muted, NO, NO);
    const int floorY = 355, range = 96;
    double scale = pow(10, floor(log10((double)peak)));
    double axis = ceil(peak / scale * 2) * scale / 2;
    for (int j = 0; j < 3; j++) {
        int y = floorY - j * range / 2;
        rule(64, y, 816, 1);
        label(shortNumber(llround(axis * j / 2)), 7, y - 7, 50, 11, Muted, NO, YES);
        if (!_claude)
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
        if (_claude || !valid(r) || !r.hour) {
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
        if (_claude || !valid(r) || !r.hour)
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
        label(_claude && r.hour    ? fmt(@"%@ output", number(r.output))
              : r.hour && valid(r) ? fmt(@"Quota change   +%g pp", r.last - r.first)
                                   : @"No comparable samples",
              x + 13, 315, 178, 12, Amber, NO, NO);
    }
}
- (void)drawRates {
    double rate = pooledRate(current), reference = pooledRate(history);
    double diff = 100 * (rate / reference - 1);
    NSArray *names = @[ @"Tokens / 1 pp", @"Prior 7 days", @"vs. prior 7 days", @"Observed change" ];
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
        fmt(@"%d eligible hours", current.hours)
    ];
    [self metrics:names values:values details:details];
    label(@"Tokens per percentage point", 28, 217, 342, 17, Ink, YES, NO);
    rounded(NSMakeRect(517, 223, 16, 10), 3, Mint, nil);
    label(@"Hourly", 540, 219, 75, 13, Muted, NO, NO);
    rounded(NSMakeRect(611, 223, 16, 10), 3, Amber, nil);
    label(@"Below reference", 634, 219, 124, 13, Muted, NO, NO);
    label(@"– –  Prior 7 days", 778, 219, 137, 13, rgb(0xb0adff), NO, NO);
    double top = isfinite(reference) ? reference : 1;
    for (int i = 0; i < 24; i++)
        top = fmax(top, perPoint(slots[i]));
    double scale = pow(10, floor(log10(top))), axis = ceil(top / scale * 2) * scale / 2;
    for (int j = 0; j < 3; j++) {
        rule(64, 355 - 48 * j, 816, 1);
        label(shortNumber(llround(axis * j / 2)), 3, 348 - 48 * j, 55, 11, Muted, NO, YES);
    }
    for (int i = 0; i < 24; i++) {
        CGFloat x = 81 + 34 * i;
        Hour r = slots[i];
        double value = perPoint(r);
        if (i == hover)
            rounded(NSMakeRect(x - 16, 253, 32, 106), 6, [Ink colorWithAlphaComponent:.07], nil);
        if (isfinite(value)) {
            CGFloat height = MAX(2, 96 * value / axis);
            rounded(NSMakeRect(x - 10, 355 - height, 20, height), 4, value < reference ? Amber : Mint, nil);
        } else if (r.hour)
            label(@"—", x - 6, 335, 20, 12, Muted, NO, NO);
        label(fmt(@"%02lld", (start + i + 9) % 24), x - 7, 365, 25, 11, i == hover ? Ink : Muted, NO, NO);
    }
    if (isfinite(reference)) {
        CGFloat y = 355 - 96 * reference / axis;
        NSBezierPath *line = [NSBezierPath bezierPath];
        [line moveToPoint:NSMakePoint(64, y)];
        [line lineToPoint:NSMakePoint(880, y)];
        [line setLineDash:(CGFloat[]){6, 4} count:2 phase:0];
        [rgb(0xb0adff) setStroke];
        line.lineWidth = 1.6;
        [line stroke];
    }
    if (hover >= 0) {
        Hour r = slots[hover];
        CGFloat x = hover < 17 ? 100 + 34 * hover : -145 + 34 * hover;
        rounded(NSMakeRect(x, 262, 208, 81), 10, rgb(0x222c38), rgb(0x424f5e));
        label(stamp((start + hover) * 3600, @"MMM d, HH:mm 'KST'"), x + 12, 271, 190, 12, Ink, YES, NO);
        label(isfinite(perPoint(r)) ? fmt(@"%@ tokens / pp", number(llround(perPoint(r))))
              : r.hour              ? @"No hourly estimate"
                                    : @"No activity recorded",
              x + 12, 292, 190, 13, Mint, YES, NO);
        label(isfinite(rolling[hover]) ? fmt(@"3h pooled    %@ / pp", rateLabel(rolling[hover]))
                                       : @"No 3h estimate",
              x + 12, 315, 185, 12, Muted, NO, NO);
    }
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
    rounded(NSMakeRect(27, 251, 890, 30), 6, Panel, nil);
    for (int i = 0; i < 6; i++)
        label(titles[i], left[i], 258, width[i], 12, Muted, YES, i >= 3);
    int y = 281;
    for (NSDictionary *row in models) {
        Count n = [row[@"total"] longLongValue];
        double share = (double)n / totalTokens;
        NSString *provider = row[@"provider"];
        NSString *name =
            @{@"claude" : @"Claude Code", @"codex" : @"Codex", @"antigravity" : @"Antigravity"}[provider]
                ?: provider;
        NSColor *color = [provider isEqual:@"claude"]  ? Amber
                         : [provider isEqual:@"codex"] ? Mint
                                                       : rgb(0xb0adff);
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

- (void)drawTable {
    BOOL rates = _mode == RateMode;
    label(rates ? @"Hourly comparison" : @"Hourly breakdown", 28, 397, 240, 17, Ink, YES, NO);
    if (rates)
        label(@"1 pp = one percentage point of weekly quota", 340, 400, 574, 12, Muted, NO, YES);
    else if (_claude)
        label(@"Local assistant messages  ·  quota unavailable", 340, 400, 574, 12, Muted, NO, YES);
    else
        label(latest.seen ? fmt(@"Last quota sample   %@ KST", stamp(latest.seen, @"MMM d, HH:mm"))
                          : @"No weekly quota samples",
              537, 400, 378, 12, Muted, NO, YES);
    NSArray *titles = @[
        @"Hour", @"Total tokens", @"Uncached in", @"Output", @"Weekly used", @"Change", @"pp / 1M",
        @"Sample"
    ];
    int left[] = {38, 136, 268, 378, 468, 603, 689, 793}, width[] = {97, 120, 100, 80, 119, 75, 78, 123};
    if (rates) {
        titles = @[
            @"Hour", @"Total tokens", @"Change", @"Tokens / 1 pp", @"3h pooled", @"vs. prior 7d",
            @"Cache %", @"Sample"
        ];
        int positions[] = {38, 135, 252, 333, 466, 589, 704, 798},
            widths[] = {95, 109, 70, 119, 110, 102, 78, 115};
        memcpy(left, positions, sizeof left);
        memcpy(width, widths, sizeof width);
    } else if (_claude)
        titles = @[
            @"Hour", @"Total tokens", @"Input + writes", @"Output", @"Cached input", @"Cache %",
            @"T3 share", @"Sample"
        ];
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
        NSString *note = r.flags & Mixed      ? @"Mixed"
                         : r.flags & Reset    ? @"Reset"
                         : r.flags & Gap      ? @"Gap"
                         : r.flags & Reversal ? @"Dip"
                         : r.flags & Partial  ? @"Partial"
                         : r.first < 0        ? @"No quota"
                                              : @"";
        if (_claude)
            note = @"";
        if (r.hour == self.now / 3600)
            note = note.length ? fmt(@"Current · %@", note) : @"Current";
        NSArray *cells = @[
            stamp(r.hour * 3600, @"MMM d, HH:mm"), number(r.total), number(r.input), number(r.output),
            r.first >= 0 ? fmt(@"%g → %g%%", r.first, r.last) : @"—",
            ok ? fmt(@"+%g pp", r.last - r.first) : @"—",
            ok && r.total ? fmt(@"%.4f", (r.last - r.first) * 1e6 / r.total) : @"—", note
        ];
        NSString *cached = r.total ? fmt(@"%.1f%%", 100. * r.cached / r.total) : @"—";
        if (rates) {
            double rate = perPoint(r), diff = 100 * (rate / pooledRate(history) - 1);
            cells = @[
                cells[0], cells[1], cells[5], isfinite(rate) ? number(llround(rate)) : @"—",
                isfinite(rolling[i]) ? number(llround(rolling[i])) : @"—", deltaLabel(diff), cached, note
            ];
            for (int k = 0; k < 8; k++)
                label(cells[k], left[k], y + 10, width[k], k == 7 ? 12 : 13,
                      k == 7               ? Muted
                      : k == 3             ? Mint
                      : k == 5 && diff < 0 ? Amber
                                           : Ink,
                      k == 3, k > 0 && k < 7);
        } else {
            if (_claude)
                cells = @[
                    cells[0], cells[1], cells[2], cells[3], number(r.cached), cached,
                    r.total ? fmt(@"%.1f%%", 100. * r.t3 / r.total) : @"—", note
                ];
            for (int k = 0; k < 8; k++)
                label(cells[k], left[k], y + 10, width[k], k == 7 ? 12 : 13,
                      k == 7                                         ? Muted
                      : k == 1                                       ? Mint
                      : !_claude && k == 5 && ok && r.last > r.first ? Amber
                                                                     : Ink,
                      k == 1, k > 0 && k < 7);
        }
        rule(28, y + RowHeight - 1, 888, 1);
    }
    if (!n)
        label(_data ? @"No local activity for this selection. Try an earlier period or another model."
                    : @"Reading usage…",
              38, 475, 690, 14, Muted, NO, NO);
    int y = TableY + MAX(n, 3) * RowHeight + 14;
    if (_claude && !_failed) {
        label(@"Input includes cache writes. Cache reads are counted separately. Claude Code logs do not "
              @"include weekly quota samples.",
              28, y, 895, 12, Muted, NO, NO);
        return;
    }
    if (rates && !_failed) {
        label(@"Rates include cached tokens. Pooled values divide eligible tokens by total quota change, "
              @"including hours with no visible change.",
              28, y, 890, 12, Muted, NO, NO);
        label(@"Mixed-model hours have no per-model rate. Resets and changes across gaps are excluded. "
              @"Account rounding can affect estimates.",
              28, y + 21, 890, 12, Muted, NO, NO);
        return;
    }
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
    [self drawTitle];
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:0 yBy:ToolbarHeight];
    [transform concat];
    if (_mode == ModelsMode)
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
