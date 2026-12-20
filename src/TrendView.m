#import "TrendView.h"
#import "Drawing.h"

@implementation TrendState
- (instancetype)init {
    if ((self = [super init])) {
        _model = @"";
        _filter = AllSources;
        _monthly = YES;
        _day = -1;
    }
    return self;
}
- (void)selectProvider:(NSInteger)provider model:(NSString *)model {
    _filter = provider;
    _model = model;
    _day = -1;
    _changed(YES);
}
- (void)selectOffset:(int)offset {
    _offset = MAX(0, offset);
    _day = -1;
    _changed(YES);
}
- (void)update:(Count)now {
    if (!_report || (_readHour && !_loading && _readHour != now / 3600)) {
        _report = trendReport(_history, now, _monthly, _offset, _filter, _model, _metric);
        if (_day >= MAX(_report.current.end - _report.current.start,
                        _report.previous.end - _report.previous.start) /
                        24)
            _day = -1;
    }
}
@end

// All hit testing and drawing use the same top-down coordinates as Dashboard.
enum {
    PlotLeft = 109,
    PlotTop = 295,
    PlotSpan = 781,
    PlotBase = 426,
    StripLeft = 43,
    StripTop = 550,
    StripSpan = 528,
    StripBase = 639,
    ModelTop = 701,
    ModelRow = 48,
    ModelHead = 81,
    HeatLeft = 102,
    HeatCell = 21
};
static NSRect chartRect(void) {
    return NSMakeRect(PlotLeft, PlotTop - 6, PlotSpan, PlotBase - PlotTop + 42);
}
static NSRect stripRect(void) {
    return NSMakeRect(StripLeft, StripTop, StripSpan, StripBase - StripTop + 28);
}
static NSRect returnRect(void) {
    return NSMakeRect(44, 220, 105, 30);
}
static int barCount(TrendReport *r, int day) {
    if (day >= 0)
        return 24;
    Count hours = MAX(r.current.stop - r.current.start, r.previous.stop - r.previous.start);
    return MAX(1, (int)((hours + 23) / 24));
}
static int indexAt(NSPoint p, NSRect rect, int count) {
    if (!NSPointInRect(p, rect) || !count)
        return -1;
    return MIN(count - 1, (int)((p.x - NSMinX(rect)) * count / NSWidth(rect)));
}
static CGFloat bottomPanel(TrendReport *r) {
    return ModelTop + ModelHead + MAX(1, r.models.count) * ModelRow + 25;
}
static NSRect modelRect(TrendReport *r) {
    return NSMakeRect(40, ModelTop + ModelHead, 865, r.models.count * ModelRow);
}
static NSRect sourceRect(TrendReport *r) {
    return NSMakeRect(633, bottomPanel(r) + 55, 270, 4 * 43);
}
static NSRect heatRect(TrendReport *r) {
    return NSMakeRect(HeatLeft, bottomPanel(r) + 77, HeatCell * 24, 21 * 7);
}
static NSColor *changeColor(double change) {
    if (!isfinite(change) || fabs(change) < .05)
        return Muted;
    return change > 0 ? Amber : rgb(0x66deb5);
}
static NSString *difference(TrendPair pair, TrendMetric metric) {
    if (!pair.current.events || !pair.previous.events)
        return @"—";
    Count diff = volumeFor(pair.current, metric) - volumeFor(pair.previous, metric);
    return fmt(@"%@%@", diff > 0 ? @"+" : diff < 0 ? @"−" : @"", shortNumber(llabs(diff)));
}
static NSString *recorded(Volume v, TrendMetric metric) {
    return v.events ? shortNumber(volumeFor(v, metric)) : @"—";
}
static NSString *rangeCaption(TrendPeriod p, BOOL monthly) {
    if (monthly)
        return stamp(p.start * 3600, @"MMMM yyyy");
    return fmt(@"%@ – %@", stamp(p.start * 3600, @"MMM d"), stamp((p.end - 1) * 3600, @"MMM d, yyyy"));
}
static NSString *changeText(double delta) {
    if (isfinite(delta) && fabs(delta) < .05)
        return @"0.0%";
    if (isfinite(delta) && fabs(delta) >= 10000)
        return fmt(@"%+.0f%%", delta);
    return deltaLabel(delta);
}
static double maxTick(Count peak) {
    if (peak < 5)
        return 4;
    double base = pow(10, floor(log10(peak)));
    return ceil(peak / base * 2) * base / 2;
}
static void centerText(NSString *s, CGFloat x, CGFloat y, CGFloat width, CGFloat size, NSColor *color) {
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightRegular];
    CGFloat w = MIN(width, ceil([s sizeWithAttributes:@{NSFontAttributeName : font}].width) + 2);
    label(s, round(x - w / 2), y, w, size, color, NO, NO);
}
static void bar(CGFloat x, CGFloat bottom, CGFloat width, CGFloat height, NSColor *fill) {
    if (height <= 0)
        return;
    height = MAX(2, height);
    rounded(NSMakeRect(x - width / 2, bottom - height, width, height), MIN(4, MIN(width, height) / 2), fill,
            nil);
}
static void legend(NSString *title, CGFloat x, CGFloat y, CGFloat width, NSColor *color) {
    rounded(NSMakeRect(x, y + 4, 10, 10), 3, color, nil);
    label(title, x + 17, y, width - 17, 13, Muted, NO, NO);
}
static void metricCard(int i, NSString *name, NSString *value, NSString *detail, NSString *icon,
                       NSColor *color) {
    CGFloat x = 27 + 226 * i;
    panel(NSMakeRect(x, 83, 212, 112));
    glyph(icon, x + 184, 109, 14, Muted);
    label(name, x + 17, 100, 158, 13, Muted, NO, NO);
    label(value, x + 16, 120, 184, value.length > 9 ? 22 : 27, color, YES, NO);
    label(detail, x + 17, 162, 180, 12, Muted, NO, NO);
}
static void drawMetrics(TrendReport *r) {
    TrendPair p = r.overall;
    TrendMetric m = r.metric;
    BOOL paired = comparable(r) && p.current.events && p.previous.events;
    double delta = paired ? volumeChange(p, m) : NAN;
    NSString *baseline = r.monthly ? @"Prior month" : @"Prior week";
    NSString *note = r.incomplete                ? @"Source unavailable"
                     : !comparable(r)            ? @"Unequal elapsed hours"
                     : !p.previous.events        ? @"No prior records"
                     : !p.current.events         ? @"No current records"
                     : !volumeFor(p.previous, m) ? @"Zero baseline"
                                                 : fmt(@"%@ tokens", difference(p, m));
    metricCard(0, m == TotalVolume ? @"Total tokens" : metricName(m), recorded(p.current, m),
               p.current.events ? fmt(@"%@ tokens", number(volumeFor(p.current, m))) : @"No records",
               @"square.stack.3d.up", Ink);
    metricCard(1, baseline, recorded(p.previous, m),
               p.previous.events ? fmt(@"%@ tokens", number(volumeFor(p.previous, m))) : @"No records",
               @"calendar", Ink);
    metricCard(2, @"Change", changeText(delta), note, @"arrow.up.arrow.down", changeColor(delta));
    double pace = dailyPace(p.current, m, r.current), prior = dailyPace(p.previous, m, r.previous);
    metricCard(3, @"Tokens / 24 h", isfinite(pace) ? shortNumber(llround(pace)) : @"—",
               isfinite(prior) ? fmt(@"Prior   %@", shortNumber(llround(prior))) : @"No prior records",
               @"clock", Ink);
}
static void drawDays(TrendReport *r, TrendState *t) {
    panel(NSMakeRect(27, 209, 890, 268));
    int day = t.day, n = barCount(r, day);
    BOOL hourly = day >= 0;
    int selected = indexAt(t.pointer, chartRect(), n);
    if (hourly) {
        rounded(returnRect(), 8, NSPointInRect(t.pointer, returnRect()) ? Track : Raised, Border);
        glyph(@"chevron.left", 59, 235, 10, Accent);
        label(@"All days", 73, 227, 68, 13, Accent, YES, NO);
    }
    label(hourly ? @"Hourly comparison" : @"Daily comparison", hourly ? 165 : 47, 224, 293, 17, Ink, YES,
          NO);
    NSString *subtitle = hourly           ? @"Local usage by hour  ·  KST"
                         : r.incomplete   ? @"Some sources are unavailable. Changes are hidden."
                         : !comparable(r) ? @"The current month exceeds the prior month’s length."
                         : r.current.stop != r.current.end
                             ? fmt(@"Completed hours through %@ KST  ·  Select a day for hours",
                                   stamp(r.current.stop * 3600, @"MMM d, HH:mm"))
                             : @"Full calendar periods  ·  Select a day for hours";
    label(subtitle, 47, 252, 650, 12.5, r.incomplete || !comparable(r) ? Amber : Muted, NO, NO);
    NSString *pattern = hourly ? @"MMM d" : r.monthly ? @"MMM yyyy" : @"'Week of' MMM d";
    NSColor *prior = rgb(0x8276bc);
    if (!hourly || r.current.start + day * 24 < r.current.end)
        legend(stamp((r.current.start + MAX(0, day) * 24) * 3600, pattern), 605, 228, 145, Blue);
    if (!hourly || r.previous.start + day * 24 < r.previous.end)
        legend(stamp((r.previous.start + MAX(0, day) * 24) * 3600, pattern), 757, 228, 145, prior);
    TrendPair *buckets = hourly ? r->hours + day * 24 : r->days;
    Count peak = 0;
    for (int i = 0; i < n; i++)
        peak = MAX(peak,
                   MAX(volumeFor(buckets[i].current, r.metric), volumeFor(buckets[i].previous, r.metric)));
    double max = maxTick(peak);
    for (int j = 0; j <= 4; j++) {
        CGFloat y = round(PlotBase - (PlotBase - PlotTop) * j / 4.);
        rule(PlotLeft, y, PlotSpan, 1);
        label(peak || !j ? shortNumber(llround(max * j / 4)) : @"", 33, y - 8, 64, 11.5, Muted, NO, YES);
    }
    CGFloat cell = PlotSpan / (CGFloat)n, width = MIN(28, cell * .34);
    for (int i = 0; i < n; i++) {
        CGFloat x = PlotLeft + (i + .5) * cell;
        if (selected == i)
            rounded(NSMakeRect(x - cell / 2, PlotTop - 7, cell, PlotBase - PlotTop + 12), 6, White(.055),
                    nil);
        TrendPair p = buckets[i];
        Count c = volumeFor(p.current, r.metric), b = volumeFor(p.previous, r.metric);
        bar(x - width * .56, PlotBase, width, (PlotBase - PlotTop) * c / max,
            selected == i ? Accent : Blue);
        bar(x + width * .56, PlotBase, width, (PlotBase - PlotTop) * b / max,
            selected == i ? Violet : prior);
        NSString *tick = hourly      ? fmt(@"%02d", i)
                         : r.monthly ? fmt(@"%d", i + 1)
                                     : stamp((r.current.start + i * 24) * 3600, @"EEE d");
        centerText(tick, x, 439, cell - 1, 11.5, i == selected ? Ink : Muted);
    }
    if (!r.overall.current.events && !r.overall.previous.events)
        centerText(@"No usage recorded in these periods", 498, 350, 490, 14, Muted);
}
static void drawTimeline(TrendReport *r, NSPoint p) {
    panel(NSMakeRect(27, 491, 562, 196));
    label(r.monthly ? @"Monthly totals" : @"Weekly totals", 47, 508, 230, 16, Ink, YES, NO);
    TrendPeriod last = r->columns[TrendPeriods - 1].period;
    NSString *info = last.stop != last.end
                         ? fmt(@"%@ to date  ·  Select a period",
                               stamp(last.start * 3600, r.monthly ? @"MMM" : @"'Week of' M/d"))
                         : @"Select a period";
    label(info, 310, 510, 256, 12, Muted, NO, YES);
    int selected = indexAt(p, stripRect(), TrendPeriods);
    Count peak = 1;
    for (int i = 0; i < TrendPeriods; i++)
        peak = MAX(peak, volumeFor(r->columns[i].volume, r.metric));
    CGFloat cell = StripSpan / (CGFloat)TrendPeriods;
    rule(StripLeft, StripBase, StripSpan, 1);
    for (int i = 0; i < TrendPeriods; i++) {
        CGFloat x = StripLeft + (i + .5) * cell;
        TrendColumn c = r->columns[i];
        BOOL active = r.oldestColumn - i == r.offset;
        Count amount = volumeFor(c.volume, r.metric);
        if (active || selected == i)
            rounded(NSMakeRect(x - 19, StripTop - 5, 38, StripBase - StripTop + 32), 7,
                    active ? [Blue colorWithAlphaComponent:.13] : White(.05), nil);
        if (c.period.stop < c.period.end)
            glyph(@"clock", x, StripTop - 7, 10, Muted);
        if (!c.volume.events)
            centerText(@"–", x, StripBase - 19, 28, 12, Muted);
        else
            bar(x, StripBase, 25, (StripBase - StripTop) * (double)amount / peak,
                selected == i ? Accent
                : active      ? Blue
                              : rgb(0x456892));
        centerText(stamp(c.period.start * 3600, r.monthly ? @"MMM" : @"M/d"), x, 647, cell - 1, 11,
                   active ? Accent : Muted);
    }
}
static void drawComposition(TrendReport *r, NSPoint pointer) {
    panel(NSMakeRect(603, 491, 314, 196));
    label(@"Token mix", 623, 508, 128, 16, Ink, YES, NO);
    label(@"All tokens", 755, 510, 142, 12, Muted, NO, YES);
    Volume v = r.overall.current;
    Count total = volumeFor(v, TotalVolume);
    NSArray *colors = @[ Accent, Violet, rgb(0x66deb5) ];
    CGFloat x = 623;
    rounded(NSMakeRect(x, 548, 274, 10), 4, Track, nil);
    for (int i = 0; i < 3; i++) {
        TrendMetric m = (TrendMetric)(InputVolume + i);
        double share = total ? (double)volumeFor(v, m) / total : 0;
        CGFloat w = 274 * share;
        if (w > 0)
            rounded(NSMakeRect(x, 548, MAX(.5, w - 1), 10), MIN(w / 2, 3), colors[i], nil);
        CGFloat y = 575 + i * 33;
        if (NSPointInRect(pointer, NSMakeRect(615, y - 6, 290, 30)))
            rounded(NSMakeRect(614, y - 6, 292, 30), 7, White(.05), nil);
        legend(metricName(m), 623, y, 133, colors[i]);
        label(recorded(v, m), 757, y, 76, 13, Ink, YES, YES);
        label(total ? fmt(@"%.1f%%", share * 100) : @"—", 837, y, 60, 12, Muted, NO, YES);
        x += w;
    }
}
static void drawModelRows(TrendReport *r, NSPoint pointer) {
    NSRect rect = modelRect(r);
    panel(NSMakeRect(27, ModelTop, 890, bottomPanel(r) - ModelTop - 14));
    label(@"Usage by model", 47, ModelTop + 15, 286, 16, Ink, YES, NO);
    label(r.model.length ? @"Select the row to clear the model filter"
                         : @"Select a model to filter the report",
          424, ModelTop + 17, 472, 12, Muted, NO, YES);
    CGFloat head = ModelTop + 52;
    label(@"Model", 47, head, 205, 12, Muted, YES, NO);
    label(@"Provider", 270, head, 103, 12, Muted, YES, NO);
    label(@"Current", 371, head, 87, 12, Muted, YES, YES);
    label(@"Prior", 462, head, 82, 12, Muted, YES, YES);
    label(@"Difference", 549, head, 100, 12, Muted, YES, YES);
    label(@"Change", 653, head, 89, 12, Muted, YES, YES);
    label(@"Share", 772, head, 109, 12, Muted, YES, YES);
    int selected = NSPointInRect(pointer, rect) ? (int)((pointer.y - NSMinY(rect)) / ModelRow) : -1;
    Count total = volumeFor(r.overall.current, r.metric);
    for (NSUInteger i = 0; i < r.models.count; i++) {
        ModelTrend *m = r.models[i];
        TrendPair pair = m.pair;
        CGFloat y = rect.origin.y + i * ModelRow;
        rule(46, y, 851, 1);
        if (selected == (int)i)
            rounded(NSMakeRect(39, y + 1, 866, ModelRow - 1), 8, White(.055), nil);
        y += 15;
        label(m.model, 47, y, 211, 13, Ink, YES, NO);
        label(providerTitle(m.source), 270, y, 99, 13, Muted, NO, NO);
        label(recorded(pair.current, r.metric), 369, y, 89, 13, Ink, YES, YES);
        label(recorded(pair.previous, r.metric), 462, y, 82, 13, Muted, NO, YES);
        double pct = comparable(r) ? volumeChange(pair, r.metric) : NAN;
        NSString *delta = comparable(r) ? difference(pair, r.metric) : @"—";
        NSString *change = r.incomplete            ? @"—"
                           : !pair.previous.events ? @"Current only"
                           : !pair.current.events  ? @"Prior only"
                                                   : changeText(pct);
        label(delta, 547, y, 102, 13, Ink, NO, YES);
        label(change, 653, y, 89, 12, changeColor(pct), YES, YES);
        double share = total ? (double)volumeFor(pair.current, r.metric) / total : 0;
        rounded(NSMakeRect(763, y + 6, 63, 5), 2.5, Track, nil);
        if (share)
            rounded(NSMakeRect(763, y + 6, MAX(2, 63 * share), 5), 2.5, Blue, nil);
        label(total && pair.current.events ? fmt(@"%.1f%%", share * 100) : @"—", 827, y, 55, 12, Muted, NO,
              YES);
        glyph(@"chevron.right", 895, y + 8, 10, selected == (int)i ? Accent : Muted);
    }
    if (!r.models.count)
        label(@"No model records for this selection", 47, ModelTop + ModelHead + 10, 630, 13, Muted, NO,
              NO);
}
static NSArray *weekdays(void) {
    return @[ @"Mon", @"Tue", @"Wed", @"Thu", @"Fri", @"Sat", @"Sun" ];
}
static void drawActivity(TrendReport *r, NSPoint pointer) {
    CGFloat y = bottomPanel(r);
    panel(NSMakeRect(27, y, 579, 269));
    label(@"Activity by hour", 47, y + 17, 219, 16, Ink, YES, NO);
    label(@"Weekday totals  ·  KST", 295, y + 19, 286, 12, Muted, NO, YES);
    NSRect rect = heatRect(r);
    Count peak = 1;
    int active = 0, days = 0, bestHour = -1;
    for (int i = 0; i < 7; i++)
        for (int j = 0; j < 24; j++)
            peak = MAX(peak, volumeFor(r->heat[i][j], r.metric));
    for (int i = 0; i < MaxDays; i++)
        days += r->days[i].current.events > 0;
    for (int h = 0; h < MaxDays * 24; h++) {
        if (r->hours[h].current.events) {
            active++;
            if (bestHour < 0 ||
                volumeFor(r->hours[h].current, r.metric) > volumeFor(r->hours[bestHour].current, r.metric))
                bestHour = h;
        }
    }
    for (int i = 0; i < 7; i++) {
        CGFloat line = NSMinY(rect) + i * 21;
        label(weekdays()[i], 45, line + 2, 44, 12, Muted, NO, YES);
        for (int j = 0; j < 24; j++) {
            CGFloat x = NSMinX(rect) + j * HeatCell;
            if (i == 0 && j % 3 == 0)
                label(fmt(@"%02d", j), x + 1, y + 54, 29, 11.5, Muted, NO, NO);
            double fraction = (double)volumeFor(r->heat[i][j], r.metric) / peak;
            NSRect cell = NSMakeRect(x, line + 1, HeatCell - 3, 17);
            NSColor *c = fraction ? [Blue colorWithAlphaComponent:.17 + .83 * sqrt(fraction)] : White(.055);
            rounded(cell, 4, c, NSPointInRect(pointer, NSInsetRect(cell, -1, -1)) ? Ink : nil);
        }
    }
    NSString *peakText =
        bestHour < 0 ? @""
                     : fmt(@"Peak   %@  ·  %@", stamp((r.current.start + bestHour) * 3600, @"MMM d, HH:mm"),
                           recorded(r->hours[bestHour].current, r.metric));
    label(fmt(@"%d active days   ·   %d hours", days, active), 47, y + 235, 245, 12, Muted, NO, NO);
    label(peakText, 276, y + 235, 303, 12, Muted, NO, YES);
    panel(NSMakeRect(620, y, 297, 269));
    label(@"By provider", 640, y + 17, 132, 16, Ink, YES, NO);
    label(@"Change", 774, y + 19, 121, 12, Muted, NO, YES);
    for (int i = 0; i < SourceCount; i++) {
        TrendPair pair = r->sources[i];
        CGFloat line = y + 55 + 43 * i;
        BOOL over = NSPointInRect(pointer, NSMakeRect(633, line, 270, 43));
        if (over)
            rounded(NSMakeRect(631, line, 275, 42), 8, White(.055), nil);
        rule(640, line, 256, 1);
        double delta = comparable(r) ? volumeChange(pair, r.metric) : NAN;
        label(providerTitle(i), 640, line + 13, 92, 12.5, r.filter == i ? Accent : Ink, YES, NO);
        label(recorded(pair.current, r.metric), 727, line + 13, 77, 12.5, Ink, NO, YES);
        label(changeText(delta), 805, line + 13, 90, 12, changeColor(delta), YES, YES);
    }
    label(r.filter == AllSources ? @"Select a provider to filter" : @"Select again to clear the filter",
          640, y + 235, 257, 12, Muted, NO, NO);
}

static int rowAt(NSPoint point, NSRect rect, int height) {
    return NSPointInRect(point, rect) ? (int)((point.y - rect.origin.y) / height) : -1;
}
static NSString *exact(Volume v, TrendMetric metric) {
    return v.events ? fmt(@"%@ tokens", number(volumeFor(v, metric))) : @"No records";
}
static void hand(Dashboard *view, NSRect rect) {
    rect.origin.y -= BodyTop;
    [view addCursorRect:rect cursor:NSCursor.pointingHandCursor];
}
static NSRect mixRect(void) {
    return NSMakeRect(615, 569, 290, 99);
}

@implementation Dashboard (TrendDrawing)
- (NSString *)trendRange {
    TrendState *t = self.trend;
    if (!t.history && t.loading)
        return @"Reading local history…";
    TrendReport *r = t.report;
    if (!r)
        return @"Local history";
    return fmt(@"%@   ·   KST%@", rangeCaption(r.current, r.monthly),
               r.current.stop < r.current.end ? @"   ·   To date" : @"");
}
- (CGFloat)trendHeight {
    return self.trend.history ? bottomPanel(self.trend.report) + 368 : 735;
}
- (void)trendCursors {
    TrendState *t = self.trend;
    TrendReport *r = t.report;
    if (!t.history || !r)
        return;
    hand(self, t.day < 0 ? chartRect() : returnRect());
    NSRect strip = stripRect();
    CGFloat skip = MAX(0, r.oldestColumn - r.maxOffset) * StripSpan / (CGFloat)TrendPeriods;
    strip.origin.x += skip;
    strip.size.width -= skip;
    if (strip.size.width > 0)
        hand(self, strip);
    hand(self, modelRect(r));
    hand(self, sourceRect(r));
    hand(self, mixRect());
}
- (void)trendClick:(NSPoint)point {
    TrendState *t = self.trend;
    TrendReport *r = t.report;
    if (!t.history || !r)
        return;
    int i = indexAt(point, stripRect(), TrendPeriods);
    if (i >= 0) {
        if (r.oldestColumn - i <= r.maxOffset)
            [t selectOffset:r.oldestColumn - i];
        return;
    }
    if (t.day >= 0 && NSPointInRect(point, returnRect())) {
        t.day = -1;
        t.changed(NO);
        return;
    }
    int day = indexAt(point, chartRect(), barCount(r, -1));
    if (day >= 0 && t.day < 0) {
        t.day = day;
        t.changed(NO);
        return;
    }
    int model = rowAt(point, modelRect(r), ModelRow);
    if (model >= 0 && model < (int)r.models.count) {
        ModelTrend *entry = r.models[model];
        [t selectProvider:entry.source model:r.model.length ? @"" : entry.model];
        return;
    }
    int source = rowAt(point, sourceRect(r), 43);
    if (source >= 0)
        [t selectProvider:t.filter == source ? AllSources : source model:@""];
    int mix = rowAt(point, mixRect(), 33);
    if (mix >= 0) {
        TrendMetric m = (TrendMetric)(mix + InputVolume);
        t.metric = t.metric == m ? TotalVolume : m;
        t.changed(NO);
    }
}
- (void)trendHint {
    TrendState *t = self.trend;
    TrendReport *r = t.report;
    NSPoint p = t.pointer;
    if (NSEqualPoints(p, NSZeroPoint))
        return;
    int day = t.day;
    NSString *title = nil, *value = nil, *detail = nil;
    int bar = indexAt(p, chartRect(), barCount(r, day));
    int col = indexAt(p, stripRect(), TrendPeriods);
    int row = rowAt(p, modelRect(r), ModelRow);
    int weekday = rowAt(p, heatRect(r), 21);
    int mix = rowAt(p, mixRect(), 33);
    int provider = rowAt(p, sourceRect(r), 43);
    if (bar >= 0) {
        int h = day < 0 ? bar * 24 : day * 24 + bar;
        TrendPair pair = day < 0 ? r->days[bar] : r->hours[h];
        BOOL hasCurrent = r.current.start + h < r.current.end;
        title = hasCurrent ? stamp((r.current.start + h) * 3600,
                                   day < 0 ? @"EEE, MMM d" : @"EEE, MMM d, HH:mm 'KST'")
                           : @"Prior period only";
        value = exact(pair.current, r.metric);
        detail = fmt(@"Prior   %@", exact(pair.previous, r.metric));
    } else if (col >= 0) {
        TrendColumn c = r->columns[col];
        title = rangeCaption(c.period, t.monthly);
        value = exact(c.volume, r.metric);
        detail = c.period.stop < c.period.end ? @"To date · completed hours"
                                              : fmt(@"%@ usage events", number(c.volume.events));
    } else if (mix >= 0) {
        TrendMetric m = (TrendMetric)(mix + InputVolume);
        title = metricName(m);
        value = exact(r.overall.current, m);
        detail = fmt(@"Prior   %@", exact(r.overall.previous, m));
    } else if (row >= 0 && row < (int)r.models.count) {
        ModelTrend *entry = r.models[row];
        title = entry.model;
        value = exact(entry.pair.current, r.metric);
        detail = fmt(@"Prior   %@", exact(entry.pair.previous, r.metric));
    } else if (provider >= 0) {
        title = providerTitle(provider);
        value = exact(r->sources[provider].current, r.metric);
        detail = fmt(@"Prior   %@", exact(r->sources[provider].previous, r.metric));
    } else if (weekday >= 0) {
        int hour = indexAt(p, heatRect(r), 24);
        Volume v = r->heat[weekday][hour];
        title = fmt(@"%@  %02d:00 – %02d:00 KST", weekdays()[weekday], hour, hour + 1);
        value = exact(v, r.metric);
        detail = fmt(@"%@ usage events", number(v.events));
    }
    if (title)
        [self showHintAt:p title:title value:value detail:detail tint:Accent];
}
- (void)drawTrends {
    TrendState *t = self.trend;
    TrendReport *r = t.report;
    if (!t.history) {
        panel(NSMakeRect(27, 83, 890, 196));
        glyph(@"externaldrive", 68, 127, 24, Accent);
        label(@"Indexing local usage", 96, 111, 608, 20, Ink, YES, NO);
        label(t.progress ?: @"Reading files…", 96, 149, 775, 14, Muted, NO, NO);
        label(@"The first pass reads local logs. Later passes reuse the index.", 96, 200, 770, 13, Muted,
              NO, NO);
        label(@"Leaving this view stops the scan. Work since the last checkpoint is rescanned.", 96, 222,
              770, 13, Muted, NO, NO);
        return;
    }
    drawMetrics(r);
    drawDays(r, t);
    drawTimeline(r, t.pointer);
    drawComposition(r, t.pointer);
    drawModelRows(r, t.pointer);
    drawActivity(r, t.pointer);
    CGFloat y = bottomPanel(r) + 286;
    NSString *range =
        r.firstHour ? fmt(@"Recorded hours   %@ – %@ KST", stamp(r.firstHour * 3600, @"MMM d, yyyy HH:mm"),
                          stamp(r.lastHour * 3600, @"MMM d, yyyy HH:mm"))
                    : @"No completed hours recorded for this selection";
    if (t.loading)
        range = t.progress;
    label(range, 33, y, 637, 12, Muted, NO, NO);
    label(fmt(@"%@ excluded   ·   %d source errors", number(t.history.excluded), t.history.errors), 621, y,
          291, 12, t.history.errors || t.history.excluded ? Amber : Muted, NO, YES);
    BOOL partial = r.firstHour > r.previous.start && r.firstHour < r.previous.stop;
    label(partial ? @"The earliest local record falls inside the prior period. Its total may be incomplete."
                  : @"Local logs only. Missing records and zero baselines leave rates blank. Quota and T3 "
                    @"snapshot totals are excluded.",
          33, y + 23, 877, 12, partial ? Amber : Muted, NO, NO);
    [self trendHint];
}
@end
