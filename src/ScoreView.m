#import "ScoreView.h"
#import "Drawing.h"

enum {
    ScoreDays = 14,
    ScoreBarsX = 94,
    ScoreBarsY = 433,
    ScoreBarsW = 797,
    ScoreBase = 538,
    ChecksY = 610,
    MatchesY = 851,
    MatchHead = 77,
    MatchRow = 52
};
static NSColor *bandColor(int level) {
    static const unsigned colors[] = {0x50d397, 0xabe169, 0xffd353, 0xff9752, 0xff606c};
    return level < 0 ? Muted : rgb(colors[MIN(level, 4)]);
}
static BOOL uncertain(ScorePeriod *d) {
    return d.score > 0 && (d.low == 0 || severity(d.low) < severity(d.score));
}
static NSColor *scoreTint(ScorePeriod *d) {
    NSColor *tint = bandColor(severity(d.score));
    if (!uncertain(d))
        return tint;
    return d.low == 0 ? Muted : [tint blendedColorWithFraction:.48 ofColor:Muted];
}
static void centered(NSString *s, CGFloat x, CGFloat y, CGFloat width, CGFloat size, NSColor *color,
                     BOOL bold) {
    NSFont *f = [NSFont monospacedDigitSystemFontOfSize:size
                                                 weight:bold ? NSFontWeightSemibold : NSFontWeightRegular];
    CGFloat w = MIN(width, ceil([s sizeWithAttributes:@{NSFontAttributeName : f}].width) + 2);
    label(s, round(x - w / 2), y, w, size, color, bold, NO);
}
static NSString *scoreLabel(double n) {
    if (!isfinite(n))
        return @"—";
    double edge = ceil(n / 20.) * 20;
    return n < edge && edge - n <= .05 ? fmt(@"<%.0f", edge) : fmt(@"%.1f", n);
}
static NSString *boundsLabel(double lo, double hi) {
    return isfinite(lo) && isfinite(hi) ? fmt(@"%.1f – %.1f", lo, hi) : @"—";
}
static ScorePeriod *selectedDay(Dashboard *v) {
    return v.scoreOffset >= 0 && v.scoreOffset < (int)v.scores.days.count ? v.scores.days[v.scoreOffset]
                                                                          : nil;
}
static NSArray<ScorePeriod *> *periods(Dashboard *v) {
    return v.scoreHourly ? [v.scores hoursForDay:v.scoreOffset] : v.scores.days;
}
static ScorePeriod *selectedPeriod(Dashboard *v) {
    if (!v.scoreHourly)
        return selectedDay(v);
    NSArray<ScorePeriod *> *hours = periods(v);
    for (ScorePeriod *hour in hours)
        if (hour.start == v.scoreHour)
            return hour;
    return hours.firstObject;
}
static NSPoint dialPoint(CGFloat radius, double score) {
    double angle = M_PI * score / 100.;
    return NSMakePoint(206 - radius * cos(angle), 255 - radius * sin(angle));
}

// Construct the five sectors directly in the flipped AppKit coordinate system.
// The dial reads left to right, with 0 on the left and 100 on the right.
static void arc(double from, double to, CGFloat radius, CGFloat width, NSColor *color) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint:dialPoint(radius, from)];
    for (int i = 1; i <= 72; i++)
        [path lineToPoint:dialPoint(radius, from + (to - from) * i / 72.)];
    path.lineWidth = width;
    path.lineCapStyle = NSLineCapStyleRound;
    [color setStroke];
    [path stroke];
}
static void drawDial(ScorePeriod *day) {
    double score = day ? day.score : NAN;
    BOOL rated = isfinite(score);
    for (int i = 0; i < 5; i++) {
        NSColor *color = bandColor(i);
        arc(i * 20 + 2.7, (i + 1) * 20 - 2.7, 121, 16, rated ? color : [color colorWithAlphaComponent:.25]);
    }
    for (int i = 0; i <= 5; i++) {
        NSPoint p = dialPoint(147, i * 20);
        centered(fmt(@"%d", i * 20), p.x, p.y - 8, 42, 11.5, Muted, NO);
    }
    for (int i = 0; i <= 20; i++) {
        NSBezierPath *tick = [NSBezierPath bezierPath];
        [tick moveToPoint:dialPoint(i % 4 ? 99 : 94, i * 5)];
        [tick lineToPoint:dialPoint(104, i * 5)];
        tick.lineWidth = i % 4 ? 1 : 1.5;
        [White(i % 4 ? .22 : .48) setStroke];
        [tick stroke];
    }
    NSPoint center = dialPoint(0, 0);
    if (rated) {
        double angle = score * M_PI / 100.;
        NSBezierPath *needle = [NSBezierPath bezierPath];
        [needle moveToPoint:dialPoint(108, score)];
        [needle lineToPoint:NSMakePoint(center.x + 5 * sin(angle), center.y - 5 * cos(angle))];
        [needle lineToPoint:NSMakePoint(center.x - 5 * sin(angle), center.y + 5 * cos(angle))];
        [needle closePath];
        [Accent setFill];
        [needle fill];
        rounded(NSMakeRect(center.x - 10, center.y - 10, 20, 20), 10, Blue, Accent);
        rounded(NSMakeRect(center.x - 3.5, center.y - 3.5, 7, 7), 3.5, Ink, nil);
    }
    centered(scoreLabel(score), center.x, 267, 266, 32, Ink, YES);
    NSString *assessment = uncertain(day) ? roundingStatus(day) : scoreBand(score);
    NSString *band = rated ? fmt(@"%@   ·   Level %d of 5", assessment, severity(score) + 1) : @"Unrated";
    if (rated && day.score > 0 && day.low == 0)
        band = @"Inconclusive under rounding";
    centered(band, center.x, 313, 320, 14, rated ? scoreTint(day) : Muted, YES);
}

static void drawSummary(Dashboard *view, ScorePeriod *d) {
    panel(NSMakeRect(27, 83, 890, 272));
    drawDial(d);
    rule(383, 108, 1, 222);
    BOOL rated = d && d.status == ScoreReady;
    label(@"Quota drain", 411, 105, 255, 19, Ink, YES, NO);
    NSString *change = rated ? deltaLabel(100 * (d.actual / d.expected - 1)) : @"";
    label(change, 677, 104, 214, 19, rated && d.actual > d.expected ? Amber : Muted, YES, YES);
    if (!d || !d.tokens) {
        NSString *message = d              ? scoreReason(d.status)
                            : view.loading ? @"Reading local data…"
                                           : @"No closed hours with local usage";
        label(message, 411, 157, 476, 16, Ink, YES, NO);
        label(@"Each model needs 12 comparable hours on at least 3 prior days", 411, 196, 477, 13, Muted,
              NO, NO);
        label(@"and at least 5 pp of reported usage in that reference.", 411, 218, 477, 13, Muted, NO, NO);
        label(@"Only completed hours with one known model qualify.", 411, 266, 475, 13, Muted, NO, NO);
        return;
    }
    label(fmt(@"%@ matched tokens   ·   %d model%@", number(d.tokens), d.supportedModels,
              d.supportedModels == 1 ? @"" : @"s"),
          411, 136, 476, 13, Muted, NO, NO);
    double peak = MAX(d.actual, d.expected);
    for (int i = 0; i < 2; i++) {
        CGFloat y = 173 + i * 48;
        double value = i ? d.expected : d.actual;
        label(i ? @"Expected" : @"Observed", 411, y, 121, 14, Ink, YES, NO);
        rounded(NSMakeRect(504, y + 4, 264, 10), 5, Track, nil);
        if (value > 0)
            rounded(NSMakeRect(504, y + 4, MAX(2, 264 * value / peak), 10), 5, i ? Violet : Blue, nil);
        label(fmt(@"%.2f pp", value), 776, y, 115, 14, Ink, YES, YES);
    }
    rule(411, 262, 480, 1);
    NSString *interpretation = !rated         ? scoreReason(d.status)
                               : d.score == 0 ? @"No excess over reference"
                               : d.low > 0    ? @"Excess persists under rounding"
                                              : @"Rounding could explain the difference";
    label(interpretation, 411, 279, 480, 14, !rated ? Amber : Ink, YES, NO);
    label(rated ? fmt(@"%+.2f pp vs. expected   ·   %.1f – %.1f under ±0.5 pp rounding",
                      d.actual - d.expected, d.low, d.high)
                : @"Minimum sample requirements apply before scoring.",
          411, 304, 480, 13, Muted, NO, NO);
}
// Daily columns are active dates. Hourly columns always run from 00 to 23 KST,
// so a gap stays in its actual position instead of compressing the timeline.
static int columnCount(Dashboard *v) {
    if (v.scoreHourly)
        return selectedDay(v) ? 24 : 0;
    return MIN(ScoreDays, (int)v.scores.days.count);
}
static int columnIndex(Dashboard *v, int column) {
    if (v.scoreHourly) {
        Count start = selectedDay(v).start + column;
        NSArray<ScorePeriod *> *hours = periods(v);
        for (NSUInteger i = 0; i < hours.count; i++)
            if (hours[i].start == start)
                return (int)i;
        return -1;
    }
    int n = columnCount(v);
    int first = MIN((int)v.scores.days.count - n, MAX(0, v.scoreOffset - ScoreDays / 2));
    return first + n - 1 - column;
}
static NSRect historyRect(void) {
    return NSMakeRect(ScoreBarsX, ScoreBarsY - 9, ScoreBarsW, ScoreBase - ScoreBarsY + 47);
}
static int hoveredPeriod(Dashboard *view, NSPoint p) {
    int n = columnCount(view);
    if (!n || !NSPointInRect(p, historyRect()))
        return -1;
    return columnIndex(view, MIN(n - 1, (int)((p.x - ScoreBarsX) * n / ScoreBarsW)));
}
static void drawHistory(Dashboard *v) {
    panel(NSMakeRect(27, 369, 890, 227));
    label(v.scoreHourly ? @"Hourly index" : @"Daily index", 47, 385, 243, 17, Ink, YES, NO);
    label(v.scoreHourly ? @"Select an hour (KST)   ·   — Unrated   ·   Reset markers in violet"
                        : @"Select an active day   ·   Reset markers in violet",
          317, 389, 578, 12.5, Muted, NO, YES);
    int n = columnCount(v);
    if (!n) {
        centered(@"No completed hours with local usage", 472, 466, 432, 14, Muted, NO);
        return;
    }
    int hover = hoveredPeriod(v, v.scorePointer);
    NSArray<ScorePeriod *> *items = periods(v);
    ScorePeriod *selected = selectedPeriod(v);
    uint32_t resetMask = selectedDay(v).resetMask;
    double max = 20;
    int indices[24];
    for (int i = 0; i < n; i++) {
        indices[i] = columnIndex(v, i);
        if (indices[i] < 0)
            continue;
        double score = items[indices[i]].score;
        if (isfinite(score))
            max = MAX(max, ceil(score / 20.) * 20);
    }
    for (int i = 0; i <= 4; i++) {
        CGFloat y = round(ScoreBase - (ScoreBase - ScoreBarsY) * i / 4.);
        rule(ScoreBarsX, y, ScoreBarsW, 1);
        label(fmt(@"%.0f", max * i / 4.), 34, y - 8, 45, 11.5, Muted, NO, YES);
    }
    CGFloat cell = ScoreBarsW / (CGFloat)n, width = MIN(34, cell * .61);
    for (int i = 0; i < n; i++) {
        int index = indices[i];
        ScorePeriod *d = index >= 0 ? items[index] : nil;
        BOOL active = d && d == selected;
        BOOL highlight = active || (d && index == hover);
        CGFloat x = ScoreBarsX + (i + .5) * cell;
        if (highlight)
            rounded(NSMakeRect(x - MIN(27, cell / 2 - 1), ScoreBarsY - 8, MIN(54, cell - 2),
                               ScoreBase - ScoreBarsY + 42),
                    7, active ? [Blue colorWithAlphaComponent:.14] : White(.045), nil);
        if (v.scoreHourly ? (resetMask & (1u << i)) : d.resets) {
            CGFloat at = round(x - cell / 2 + 1);
            [Violet setFill];
            NSRectFill(NSMakeRect(at, ScoreBarsY, 1, ScoreBase - ScoreBarsY));
            glyph(@"arrow.clockwise", at, ScoreBarsY - 9, 10, Violet);
        }
        if (d && isfinite(d.score)) {
            CGFloat h = MAX(3, (ScoreBase - ScoreBarsY) * d.score / max);
            rounded(NSMakeRect(x - width / 2, ScoreBase - h, width, h), MIN(4, h / 2),
                    [scoreTint(d) colorWithAlphaComponent:highlight ? 1 : .78], nil);
        } else if (d)
            centered(@"—", x, ScoreBase - 24, cell - 2, 13, Muted, NO);
        NSString *tick = v.scoreHourly ? fmt(@"%02d", i) : stamp(d.start * 3600, @"M/d");
        centered(tick, x, ScoreBase + 12, cell - 2, 12, active ? Accent : d ? Muted : White(.36), active);
    }
}
static void drawChecks(ScorePeriod *d) {
    panel(NSMakeRect(27, ChecksY, 545, 227));
    panel(NSMakeRect(586, ChecksY, 331, 227));
    label(@"Sensitivity checks", 47, ChecksY + 17, 317, 16, Ink, YES, NO);
    label(@"Index points", 370, ChecksY + 19, 181, 12, Muted, NO, YES);
    label(@"Sample coverage", 606, ChecksY + 17, 238, 16, Ink, YES, NO);
    NSArray *titles = @[
        @"Rounding at ±0.5 pp per reading", @"Omit one reference day at a time",
        @"Exclude hours with recovered dips", @"Exclude cache reads"
    ];
    NSArray *values = d ? @[ boundsLabel(d.low,d.high), boundsLabel(d.omitLow,d.omitHigh),
                             scoreLabel(d.noDips), scoreLabel(d.noCache) ] : nil;
    NSArray *facts = @[ @"Matched tokens", @"Hours scored", @"Reference sample", @"Recovered dips" ];
    NSArray *stats = d ? @[ fmt(@"%.1f%%", d.coverage), fmt(@"%d of %d",d.hours,d.active),
                            fmt(@"%d h  ·  %d days", d.referenceHours,d.referenceDays), fmt(@"%d h",d.dips) ] : nil;
    for (int i = 0; i < 4; i++) {
        CGFloat y = ChecksY + 51 + i * 41;
        rule(47, y, 505, 1);
        label(titles[i], 47, y + 12, 348, 13, Muted, NO, NO);
        label(d ? values[i] : @"—", 395, y + 12, 157, 13, Ink, YES, YES);
        rule(606, y, 290, 1);
        label(facts[i], 606, y + 12, 155, 13, Muted, NO, NO);
        label(d ? stats[i] : @"—", 755, y + 12, 141, 13, Ink, YES, YES);
    }
}
static CGFloat methodTop(ScorePeriod *d) {
    return MatchesY + MatchHead + MAX(1, d.matches.count) * MatchRow + 25;
}
static NSRect matchesRect(ScorePeriod *d) {
    return NSMakeRect(40, MatchesY + MatchHead, 864, d.matches.count * MatchRow);
}
static int matchAt(ScorePeriod *d, NSPoint p) {
    return NSPointInRect(p, matchesRect(d)) ? (int)((p.y - MatchesY - MatchHead) / MatchRow) : -1;
}
static void drawMatches(ScorePeriod *d, Dashboard *view) {
    panel(NSMakeRect(27, MatchesY, 890, methodTop(d) - MatchesY - 14));
    label(@"Model references", 47, MatchesY + 15, 280, 16, Ink, YES, NO);
    Count start = selectedDay(view).start;
    if (d)
        label(fmt(@"Prior 28 days   ·   %@ – %@",
                  stamp((start - 24 * ReferenceDays) * 3600, @"MMM d, yyyy"),
                  stamp((start - 1) * 3600, @"MMM d, yyyy")),
              388, MatchesY + 17, 506, 12, Muted, NO, YES);
    CGFloat y = MatchesY + 50;
    label(@"Model", 47, y, 223, 12, Muted, YES, NO);
    label(@"Target tokens", 265, y, 120, 12, Muted, YES, YES);
    label(@"Prior hours", 391, y, 100, 12, Muted, YES, YES);
    label(@"Prior pp / 1M", 497, y, 116, 12, Muted, YES, YES);
    label(@"Expected", 621, y, 125, 12, Muted, YES, YES);
    label(@"Observed", 758, y, 125, 12, Muted, YES, YES);
    if (!d.matches.count)
        label(@"No aligned hours with a known model", 47, MatchesY + MatchHead + 11, 630, 13, Muted, NO,
              NO);
    int hover = matchAt(d, view.scorePointer);
    for (NSUInteger i = 0; i < d.matches.count; i++) {
        ScoreMatch *m = d.matches[i];
        y = MatchesY + MatchHead + MatchRow * i;
        rule(46, y, 851, 1);
        if (hover == (int)i)
            rounded(NSMakeRect(39, y + 1, 866, MatchRow - 1), 8, White(.05), nil);
        label(m.model, 47, y + 8, 215, 13, Ink, YES, NO);
        label(m.supported ? fmt(@"%d reference days", m.reference.days) : @"Insufficient history", 47,
              y + 26, 222, 11.5, m.supported ? Muted : Amber, NO, NO);
        label(shortNumber(m.target.tokens), 265, y + 17, 120, 13, Ink, YES, YES);
        label(number(m.reference.hours), 391, y + 17, 100, 13, Muted, NO, YES);
        label(m.supported ? fmt(@"%.4f", m.reference.points * 1e6 / m.reference.tokens) : @"—", 497, y + 17,
              116, 13, Muted, NO, YES);
        label(m.supported ? fmt(@"%.2f pp", m.expected) : @"—", 621, y + 17, 125, 13, Violet, YES, YES);
        label(fmt(@"%.2f pp", m.target.points), 758, y + 17, 125, 13, Accent, YES, YES);
        glyph(@"chevron.right", 895, y + 25, 10, Muted);
    }
}
static void drawMethod(ScorePeriod *d, BOOL hourly) {
    CGFloat y = methodTop(d);
    panel(NSMakeRect(27, y, 890, 219));
    label(@"Calculation", 47, y + 16, 254, 16, Ink, YES, NO);
    label(@"100 × max(0, 1 − expected / observed)", 347, y + 17, 548, 14, Ink, YES, YES);
    for (int i = 0; i < 5; i++) {
        CGFloat x = 47 + i * 171;
        rounded(NSMakeRect(x, y + 53, 163, 5), 2.5, bandColor(i), nil);
        label(fmt(@"%d   %@", i * 20, scoreBand(i * 20)), x, y + 67, 163, 12, Muted, YES, NO);
    }
    label(@"Expected usage applies each model’s historical rate to matched tokens with a similar cache and "
          @"output mix.",
          47, y + 102, 849, 13, Muted, NO, NO);
    label(hourly ? @"An hour needs 50% coverage and 1 expected pp. Its reference needs 12 comparable hours across 3 prior days and 5 pp."
                 : @"Each model needs 12 prior hours across 3 days and 5 pp. Scoring requires 3 target hours, 50% "
                   @"coverage and 3 expected pp.",
          47, y + 126, 849, 13, Muted, NO, NO);
    label(@"A score of 50 means twice the expected drain. Zero observed drain scores 0 when the sample "
          @"qualifies.",
          47, y + 150, 849, 13, Muted, NO, NO);
    label(@"This local comparison cannot establish billing errors. Other devices and delayed readings can "
          @"affect the result.",
          47, y + 174, 849, 13, Muted, NO, NO);
}
@implementation Dashboard (ScoreDrawing)
- (CGFloat)scoreHeight {
    return methodTop(selectedPeriod(self)) + 249;
}
- (NSString *)scoreRange {
    ScorePeriod *d = selectedPeriod(self);
    if (self.scoreHourly)
        return d ? fmt(@"%@  ·  %@–%@ KST", stamp(d.start * 3600, @"EEE, MMM d, yyyy"),
                       stamp(d.start * 3600, @"HH:mm"), stamp((d.start + 1) * 3600, @"HH:mm"))
                 : @"Completed hours  ·  KST";
    return d ? fmt(@"%@  ·  KST%@", stamp(d.start * 3600, @"EEE, MMM d, yyyy"),
                   d.partial ? @"  ·  To date" : @"")
             : @"Active days  ·  KST";
}
- (void)scoreCursors {
    if (!self.scores.days.count)
        return;
    NSRect rect = historyRect();
    rect.origin.y -= BodyTop;
    int n = columnCount(self);
    CGFloat cell = rect.size.width / n;
    for (int i = 0; i < n; i++) {
        if (columnIndex(self, i) >= 0)
            [self addCursorRect:NSMakeRect(rect.origin.x + cell * i, rect.origin.y, cell, rect.size.height)
                         cursor:NSCursor.pointingHandCursor];
    }
    rect = matchesRect(selectedPeriod(self));
    rect.origin.y -= BodyTop;
    [self addCursorRect:rect cursor:NSCursor.pointingHandCursor];
}
- (void)scoreClick:(NSPoint)p {
    int index = hoveredPeriod(self, p);
    if (index >= 0) {
        if (self.scoreHourly)
            self.scoreHour = periods(self)[index].start;
        self.selectScore(self.scoreHourly ? self.scoreOffset : index, nil);
        return;
    }
    ScorePeriod *d = selectedPeriod(self);
    int row = matchAt(d, p);
    if (row >= 0 && row < (int)d.matches.count) {
        NSString *name = d.matches[row].model;
        self.selectScore(self.scoreOffset, [self.scores.model isEqual:name] ? @"" : name);
    }
}
- (void)drawScore {
    ScorePeriod *d = selectedPeriod(self);
    drawSummary(self, d);
    drawHistory(self);
    drawChecks(d);
    drawMatches(d, self);
    drawMethod(d, self.scoreHourly);
    int hovered = hoveredPeriod(self, self.scorePointer), model = matchAt(d, self.scorePointer);
    if (hovered >= 0) {
        ScorePeriod *day = periods(self)[hovered];
        NSString *format = self.scoreHourly ? @"MMM d, HH:mm 'KST'" : @"MMM d, yyyy";
        NSString *title = fmt(@"%@%@%@", stamp(day.start * 3600, format),
                              day.partial ? @"  ·  To date" : @"", day.resets ? @"  ·  Reset" : @"");
        NSString *value = isfinite(day.score)
                              ? fmt(@"%@   ·   %@", scoreLabel(day.score),
                                    uncertain(day) ? roundingStatus(day) : scoreBand(day.score))
                              : @"Unrated";
        NSString *detail = isfinite(day.score) ? fmt(@"%.2f pp vs. %.2f expected", day.actual, day.expected)
                                               : scoreReason(day.status);
        [self showHintAt:self.scorePointer title:title value:value detail:detail tint:scoreTint(day)];
    } else if (model >= 0 && model < (int)d.matches.count) {
        ScoreMatch *m = d.matches[model];
        [self showHintAt:self.scorePointer
                   title:m.model
                   value:fmt(@"%@ target tokens", number(m.target.tokens))
                  detail:fmt(@"Prior   %@ tokens · %.2f pp", shortNumber(m.reference.tokens),
                             m.reference.points)
                    tint:Accent];
    }
}
@end
