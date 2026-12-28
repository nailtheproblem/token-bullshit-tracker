#import "ScoreView.h"
#import "CodexSpeed.h"
#import "Drawing.h"

enum {
    ScoreDays = 14,
    ScoreBarsX = 94,
    ScoreBarsY = 433,
    ScoreBarsW = 797,
    ScoreBase = 538,
    RateShift = 154,
    StepsY = 456,
    StepsHead = 86,
    StepHeight = 44,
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
        label(d.speedSkipped ? fmt(@"%d h excluded for unknown speed or mixed plans.", d.speedSkipped)
                             : @"Only completed hours with one known model qualify.",
              411, 266, 475, 13, Muted, NO, NO);
        return;
    }
    NSString *basis = d.requestedTarget || d.requestedReference ? @"Adjusted for requested speed"
                                                                : @"Adjusted for reported speed";
    if (!d.acceleratedTarget && !d.acceleratedReference)
        basis = fmt(@"%d model%@ compared", d.supportedModels, d.supportedModels == 1 ? @"" : @"s");
    label(fmt(@"%@ matched tokens   ·   %@%@", shortNumber(d.tokens), basis,
              d.speedSkipped ? fmt(@"   ·   %d h excluded", d.speedSkipped) : @""),
          411, 136, 479, 13, Muted, NO, NO);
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
static NSRect historyRect(Dashboard *v) {
    return NSMakeRect(ScoreBarsX, ScoreBarsY - 9 - (v.scoreComparison ? 0 : RateShift), ScoreBarsW,
                      ScoreBase - ScoreBarsY + 47);
}
static int hoveredPeriod(Dashboard *view, NSPoint p) {
    int n = columnCount(view);
    if (!n || !NSPointInRect(p, historyRect(view)))
        return -1;
    return columnIndex(view, MIN(n - 1, (int)((p.x - ScoreBarsX) * n / ScoreBarsW)));
}
static NSString *quotaUsed(ScorePeriod *d) {
    if (!d.measured.hours || d.status == SourceFailure)
        return @"—";
    double value = d.measured.points;
    if (value > 0 && value < .01)
        return @"<0.01%";
    return fmt(floor(value) == value ? @"%.0f%%" : @"%.2f%%", value);
}
static void drawHistory(Dashboard *v) {
    BOOL rates = !v.scoreComparison;
    panel(NSMakeRect(27, 369, 890, 227));
    NSString *title = rates ? (v.scoreHourly ? @"Hourly tokens per 1%" : @"Daily tokens per 1%")
                            : (v.scoreHourly ? @"Hourly index" : @"Daily index");
    label(title, 47, 385, 267, 17, Ink, YES, NO);
    label(rates           ? fmt(@"%@   ·   — No rate   ·   Reset markers in violet",
                      v.scoreHourly ? @"Select an hour (KST)" : @"Select an active day")
          : v.scoreHourly ? @"Select an hour (KST)   ·   — Unrated   ·   Reset markers in violet"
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
    double max = rates ? 4 : 20;
    int indices[24];
    for (int i = 0; i < n; i++) {
        indices[i] = columnIndex(v, i);
        if (indices[i] < 0)
            continue;
        double score = rates ? items[indices[i]].tokensPerPercent : items[indices[i]].score;
        if (isfinite(score))
            max = MAX(max, rates ? score : ceil(score / 20.) * 20);
    }
    if (rates) {
        double tick = pow(10, floor(log10(max / 4)));
        max = 4 * tick * ceil(max / (4 * tick));
    }
    for (int i = 0; i <= 4; i++) {
        CGFloat y = round(ScoreBase - (ScoreBase - ScoreBarsY) * i / 4.);
        rule(ScoreBarsX, y, ScoreBarsW, 1);
        label(rates ? rateNumber(max * i / 4., YES) : fmt(@"%.0f", max * i / 4.), 31, y - 8, 50, 11.5,
              Muted, NO, YES);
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
        double value = rates ? d.tokensPerPercent : d.score;
        if (d && isfinite(value)) {
            CGFloat h = MAX(3, (ScoreBase - ScoreBarsY) * value / max);
            NSColor *color = rates ? (highlight ? Accent : Blue) : scoreTint(d);
            rounded(NSMakeRect(x - width / 2, ScoreBase - h, width, h), MIN(4, h / 2),
                    [color colorWithAlphaComponent:highlight ? 1 : .78], nil);
        } else if (d)
            centered(@"—", x, ScoreBase - 24, cell - 2, 13, Muted, NO);
        NSString *tick = v.scoreHourly ? fmt(@"%02d", i) : stamp(d.start * 3600, @"M/d");
        centered(tick, x, ScoreBase + 12, cell - 2, 12, active ? Accent : d ? Muted : White(.36), active);
    }
}
static void drawRateSummary(Dashboard *v, ScorePeriod *d) {
    panel(NSMakeRect(27, 83, 890, 118));
    rule(333, 101, 1, 82);
    rule(634, 101, 1, 82);
    double rate = d ? d.tokensPerPercent : NAN;
    BOOL partial = d.measured.tokens < d.raw;
    NSString *caption = v.failed            ? @"Incomplete source data"
                        : !d.measured.hours ? @"No paired readings"
                        : !isfinite(rate)   ? @"No measured change"
                        : partial           ? @"Estimate · partial readings"
                        : v.scoreHourly     ? @"Hourly average"
                                            : @"Daily average";
    label(@"Tokens per 1%", 48, 99, 262, 14, Ink, YES, NO);
    label(rateNumber(rate, NO), 48, 119, 274, rate >= 1e12 ? 23 : 29, Accent, YES, NO);
    label(caption, 48, 166, 272, 13, partial || v.failed ? Amber : Muted, NO, NO);
    label(@"Total tokens", 356, 99, 260, 14, Ink, YES, NO);
    label(d ? number(d.raw) : @"—", 356, 119, 266, d.raw >= 1e12 ? 21 : 29, Ink, YES, NO);
    NSString *coverage =
        !d.raw || v.failed ? @"—" : fmt(@"%.1f%% covered by readings", 100. * d.measured.tokens / d.raw);
    NSString *mix = speedSummary(d);
    if (mix.length && (d.fast || d.ultra))
        coverage = fmt(@"%.1f%% covered   ·   %@ speeds", 100. * d.measured.tokens / d.raw,
                       d.speedRequested ? @"Requested" : @"Reported");
    label(coverage, 356, mix.length ? 155 : 166, 263, 13, partial ? Amber : Muted, NO, NO);
    if (mix.length)
        label(mix, 356, 175, 268, 11.5, d.speedUnknown ? Amber : Muted, NO, NO);
    label(@"Measured quota used", 658, 99, 236, 14, Ink, YES, NO);
    label(quotaUsed(d), 658, 119, 236, 29, Ink, YES, NO);
    NSString *scope = v.five ? @"5-hour quota" : @"Weekly quota";
    if (!v.scoreHourly && d && !v.failed)
        scope = fmt(@"%@   ·   %d of %d hours", scope, d.measured.hours, d.active);
    label(scope, 658, 166, 243, 13, Muted, NO, NO);
}
static NSRange selectedSteps(Dashboard *v, ScorePeriod *d) {
    return [v.scores intervals:v.steps forPeriod:d hourly:v.scoreHourly];
}
static CGFloat stepsHeight(NSRange range) {
    return range.length ? StepsHead + range.length * StepHeight + 12 : 122;
}
static void drawSteps(Dashboard *v, ScorePeriod *d) {
    NSRange range = selectedSteps(v, d);
    panel(NSMakeRect(27, StepsY, 890, stepsHeight(range)));
    label(@"1% intervals", 47, StepsY + 15, 210, 17, Ink, YES, NO);
    if (!range.length) {
        NSString *reason = v.failed ? @"Incomplete source data."
                           : v.scores.model.length
                               ? @"Select All models to see account-wide intervals."
                               : @"No whole percentage changes recorded in this period.";
        centered(reason, 472, StepsY + 67, 817, 14, Muted, NO);
        return;
    }
    const QuotaStep *rows = v.steps.bytes;
    double peak = 1;
    BOOL first = NO, jumps = NO, gaps = NO;
    for (NSUInteger i = range.location; i < NSMaxRange(range); i++) {
        peak = MAX(peak, (double)rows[i].total / rows[i].points);
        first |= rows[i].initial;
        jumps |= rows[i].points > 1;
        gaps |= rows[i].gap;
    }
    label(fmt(@"Grouped by end time%@%@%@", first ? @"   ·   First may be partial" : @"",
              gaps ? @"   ·   Gap > 30 min" : @"", jumps ? @"   ·   Jumps show averages" : @""),
          232, StepsY + 19, 662, 12.5, Muted, NO, YES);
    label(@"Quota used", 48, StepsY + 56, 125, 12, Muted, YES, NO);
    label(@"Time (KST)", 198, StepsY + 56, 196, 12, Muted, YES, NO);
    label(@"Duration", 409, StepsY + 56, 117, 12, Muted, YES, YES);
    label(@"Tokens per 1%", 580, StepsY + 56, 314, 12, Muted, YES, YES);
    NSRect visible = v.visibleRect;
    visible.origin.y += BodyTop;
    for (NSUInteger i = 0; i < range.length; i++) {
        CGFloat y = StepsY + StepsHead + i * StepHeight;
        if (y + StepHeight < NSMinY(visible))
            continue;
        if (y > NSMaxY(visible))
            break;
        QuotaStep s = rows[NSMaxRange(range) - 1 - i];
        BOOL jump = s.points > 1;
        double rate = (double)s.total / s.points;
        NSColor *tint = s.initial || s.gap ? Amber : jump ? Violet : Blue;
        rule(47, y, 848, 1);
        label(fmt(@"%d%% → %d%%", s.used - s.points, s.used), 48, y + 12, 98, 14, Ink, YES, NO);
        if (s.initial)
            label(@"First", 145, y + (s.gap ? 6 : 14), 45, 12, Amber, YES, NO);
        if (s.gap)
            label(@"Gap", 145, y + (s.initial ? 22 : 14), 45, 12, Amber, YES, NO);
        BOOL priorDay = (s.from / 3600000 + 9) / 24 != (s.to / 3600000 + 9) / 24;
        NSString *from = stamp(s.from / 1000, priorDay ? @"M/d HH:mm:ss" : @"HH:mm:ss");
        label(fmt(@"%@ – %@", from, stamp(s.to / 1000, @"HH:mm:ss")), 198, y + 13, 208, 13, Ink, NO, NO);
        Count seconds = (s.to - s.from) / 1000;
        NSString *duration = !seconds          ? @"<1s"
                             : seconds >= 3600 ? fmt(@"%lldh %02lldm", seconds / 3600, seconds / 60 % 60)
                             : seconds >= 60   ? fmt(@"%lldm %02llds", seconds / 60, seconds % 60)
                                               : fmt(@"%llds", seconds);
        label(duration, 409, y + 12, 117, 14, Ink, NO, YES);
        rounded(NSMakeRect(569, y + 18, 152, 8), 4, Track, nil);
        rounded(NSMakeRect(569, y + 18, MAX(3, 152 * rate / peak), 8), 4, tint, nil);
        label(fmt(@"%@%@", rateNumber(rate, NO), jump ? @" avg" : @""), 729, y + (jump ? 4 : 12), 165, 14,
              jump ? Violet : Ink, YES, YES);
        if (jump)
            label(fmt(@"%@ total", number(s.total)), 729, y + 24, 165, 11.5, Muted, NO, YES);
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
    label(@"Expected pp / 1M", 497, y, 116, 12, Muted, YES, YES);
    label(@"Expected", 621, y, 125, 12, Muted, YES, YES);
    label(@"Observed", 758, y, 125, 12, Muted, YES, YES);
    if (!d.matches.count)
        label(d.speedSkipped ? scoreReason(MissingSpeed) : @"No aligned hours with a known model", 47,
              MatchesY + MatchHead + 11, 630, 13, Muted, NO, NO);
    int hover = matchAt(d, view.scorePointer);
    for (NSUInteger i = 0; i < d.matches.count; i++) {
        ScoreMatch *m = d.matches[i];
        y = MatchesY + MatchHead + MatchRow * i;
        rule(46, y, 851, 1);
        if (hover == (int)i)
            rounded(NSMakeRect(39, y + 1, 866, MatchRow - 1), 8, White(.05), nil);
        label(m.model, 47, y + 8, 215, 13, Ink, YES, NO);
        NSString *detail =
            m.supported ? fmt(@"%d reference days", m.reference.days) : @"Insufficient history";
        if (view.scores.provider == Codex)
            detail = fmt(@"%@   ·   %@", planLabel(m.plan).capitalizedString, detail);
        if (m.supported && (m.target.accelerated || m.reference.accelerated))
            detail = fmt(@"%@   ·   %d days   ·   %.2f× speed adj.", planLabel(m.plan).capitalizedString,
                         m.reference.days, m.speedAdjustment);
        label(detail, 47, y + 26, 222, 11.5, m.supported ? Muted : Amber, NO, NO);
        label(shortNumber(m.target.tokens), 265, y + 17, 120, 13, Ink, YES, YES);
        label(number(m.reference.hours), 391, y + 17, 100, 13, Muted, NO, YES);
        label(m.supported ? fmt(@"%.4f", m.expected * 1e6 / m.target.tokens) : @"—", 497, y + 17, 116, 13,
              Muted, NO, YES);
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
    label(@"Expected usage compares similar cache and output shares by model. Codex also accounts for "
          @"plan and speed in both periods.",
          47, y + 102, 849, 13, Muted, NO, NO);
    label(hourly ? @"An hour needs 50% coverage and 1 expected pp. Its reference needs 12 comparable hours across 3 prior days and 5 pp."
                 : @"Each model needs 12 prior hours across 3 days and 5 pp. Scoring requires 3 target hours, 50% "
                   @"coverage and 3 expected pp.",
          47, y + 126, 849, 13, Muted, NO, NO);
    label(d.speedRequested || d.requestedReference
              ? @"Some speeds come from request settings. The actual speed may differ. Unknown speeds "
                @"exclude the entire hour."
              : @"A score of 50 means twice the expected drain. Zero observed drain scores 0 when the "
                @"sample qualifies.",
          47, y + 150, 849, 13, Muted, NO, NO);
    label(@"This local comparison cannot establish billing errors. Other devices and delayed readings can "
          @"affect the result.",
          47, y + 174, 849, 13, Muted, NO, NO);
}
@implementation Dashboard (ScoreDrawing)
- (CGFloat)scoreHeight {
    if (!self.scoreComparison)
        return StepsY + stepsHeight(selectedSteps(self, selectedPeriod(self))) + 24;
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
    NSRect rect = historyRect(self);
    rect.origin.y -= BodyTop;
    int n = columnCount(self);
    CGFloat cell = rect.size.width / n;
    for (int i = 0; i < n; i++) {
        if (columnIndex(self, i) >= 0)
            [self addCursorRect:NSMakeRect(rect.origin.x + cell * i, rect.origin.y, cell, rect.size.height)
                         cursor:NSCursor.pointingHandCursor];
    }
    if (!self.scoreComparison)
        return;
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
    if (!self.scoreComparison)
        return;
    ScorePeriod *d = selectedPeriod(self);
    int row = matchAt(d, p);
    if (row >= 0 && row < (int)d.matches.count) {
        NSString *name = d.matches[row].model;
        self.selectScore(self.scoreOffset, [self.scores.model isEqual:name] ? @"" : name);
    }
}
- (void)drawScore {
    ScorePeriod *d = selectedPeriod(self);
    if (self.scoreComparison) {
        drawSummary(self, d);
        drawHistory(self);
        drawChecks(d);
        drawMatches(d, self);
        drawMethod(d, self.scoreHourly);
    } else {
        drawRateSummary(self, d);
        [NSGraphicsContext saveGraphicsState];
        NSAffineTransform *shift = [NSAffineTransform transform];
        [shift translateXBy:0 yBy:-RateShift];
        [shift concat];
        drawHistory(self);
        [NSGraphicsContext restoreGraphicsState];
        drawSteps(self, d);
    }
    int hovered = hoveredPeriod(self, self.scorePointer);
    int model = self.scoreComparison ? matchAt(d, self.scorePointer) : -1;
    if (hovered >= 0) {
        ScorePeriod *day = periods(self)[hovered];
        NSString *format = self.scoreHourly ? @"MMM d, HH:mm 'KST'" : @"MMM d, yyyy";
        NSString *title = fmt(@"%@%@%@", stamp(day.start * 3600, format),
                              day.partial ? @"  ·  To date" : @"", day.resets ? @"  ·  Reset" : @"");
        if (!self.scoreComparison) {
            NSString *value = isfinite(day.tokensPerPercent)
                                  ? fmt(@"%@ tokens / 1%%", rateNumber(day.tokensPerPercent, NO))
                                  : @"No rate";
            [self showHintAt:self.scorePointer
                       title:title
                       value:value
                      detail:fmt(@"%@ tokens   ·   %@ used%@", shortNumber(day.raw), quotaUsed(day),
                                 day.measured.tokens < day.raw ? @"   ·   Partial" : @"")
                        tint:Accent];
            return;
        }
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
