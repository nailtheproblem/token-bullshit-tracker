#import "CodexResets.h"
#import "Terminal.h"
#include <time.h>

@implementation TerminalLine
@end

#define fmt(...) [NSString stringWithFormat:__VA_ARGS__]

// Every emitted character occupies one cell. Provider-controlled labels cannot
// introduce terminal controls, embedded newlines, bidi overrides or OSC commands.
static NSString *label(NSString *s) {
    char ascii[161];
    NSUInteger n = MIN(s.length, sizeof ascii - 1);
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [s characterAtIndex:i];
        ascii[i] = c >= ' ' && c <= '~' ? (char)c : '?';
    }
    ascii[n] = 0;
    return [NSString stringWithUTF8String:ascii];
}
static NSString *number(Count n) {
    if (n >= 1000000000000LL)
        return fmt(@"%.2fT", n / 1e12);
    if (n >= 1000000000)
        return fmt(@"%.2fB", n / 1e9);
    if (n >= 1000000)
        return fmt(@"%.2fM", n / 1e6);
    if (n >= 10000)
        return fmt(@"%.1fk", n / 1e3);
    return fmt(@"%lld", n);
}
static NSString *rate(double x) {
    if (!isfinite(x))
        return @"-";
    return x >= 1e15 ? fmt(@"%.2g", x) : number(llround(x));
}
static NSString *when(Count seconds, const char *format) {
    time_t t = seconds + 9 * 3600;
    struct tm parts;
    char date[32];
    if (!gmtime_r(&t, &parts) || !strftime(date, sizeof date, format, &parts))
        return @"-";
    return [NSString stringWithUTF8String:date];
}
static NSString *bar(double value, double maximum, int width) {
    int fill = maximum > 0 && isfinite(value) ? (int)lround(fmin(1, fmax(0, value / maximum)) * width) : 0;
    return [[@"" stringByPaddingToLength:fill withString:@"="
                         startingAtIndex:0] stringByPaddingToLength:width
                                                         withString:@" "
                                                    startingAtIndex:0];
}
static NSString *sample(Hour r) {
    if (r.flags & Mixed)
        return @"mixed";
    if (r.flags & InvalidTokens)
        return @"invalid";
    if (r.flags & Conflict)
        return @"conflict";
    if (r.flags & Reset)
        return @"reset";
    if (r.flags & Gap)
        return @"gap";
    if (r.flags & Deadline)
        return @"expired";
    if (r.flags & Single)
        return @"single";
    if (r.flags & Reversal)
        return @"dip";
    if (r.flags & Partial)
        return @"partial";
    return r.first < 0 ? @"-" : @"";
}

@implementation TerminalView {
    NSMutableArray<TerminalLine *> *_lines;
    int _width, _height;
    NSArray<NSString *> *_models;
    NSDictionary<NSString *, NSNumber *> *_totals;
    NSData *_resets;
    ScoreHistory *_scores;
    Count _now;
}

- (void)setReports:(Reports *)reports {
    _reports = reports;
    if (!reports)
        _steps = nil;
    _models = nil;
    _totals = nil;
    _resets = nil;
    if (!reports || _scores.provider != _provider || _scores.five != _five)
        _scores = nil;
    else if (_scores && sameClosedReports(_scores.inputs, reports, time(NULL)))
        _scores.inputs = reports;
    else if (_page != IndexPage)
        _scores = nil;
}
- (NSArray<NSString *> *)models {
    if (!_models) {
        NSMutableDictionary *totals = [NSMutableDictionary dictionary];
        for (NSString *key in _reports) {
            NSData *data = _reports[key];
            const Hour *a = data.bytes;
            Count total = 0;
            for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++)
                total += a[i].total;
            totals[key] = @(total);
        }
        _totals = totals;
        _models = [totals.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            if (!a.length || !b.length)
                return [a compare:b];
            NSComparisonResult order = [totals[b] compare:totals[a]];
            return order ?: [a compare:b];
        }];
    }
    return _models;
}
- (void)add:(LineTone)tone text:(NSString *)text {
    TerminalLine *line = [TerminalLine new];
    line.text = text.length <= (NSUInteger)_width
                    ? text
                    : [[text substringToIndex:_width - 1] stringByAppendingString:@"~"];
    line.tone = tone;
    [_lines addObject:line];
}
- (void)row:(int)i text:(NSString *)text {
    BOOL selected = i == _selected;
    [self add:selected ? Selected : Plain text:fmt(@"%c %@", selected ? '>' : ' ', text)];
}
- (NSRange)window:(int)count {
    _count = count;
    _selected = MAX(0, MIN(_selected, count - 1));
    _pageSize = MAX(1, _height - (int)_lines.count - 3);
    int start = _selected / _pageSize * _pageSize;
    return NSMakeRange(start, MIN(_pageSize, count - start));
}
- (void)hours {
    NSData *d = _reports[_model];
    const Hour *rows = d.bytes;
    int count = (int)(d.length / sizeof(Hour));
    BOOL wide = _width >= 70, extra = _width >= 100, small = _width < 50;
    NSString *columns = wide ? fmt(@"  %-*s %8s", extra ? 12 : 10, "Volume", "Matched") : @"";
    NSString *moreHeader = extra ? @"    3h/pp    Cached    Output" : @"";
    [self add:Header
         text:fmt(@"  %-9s %8s%@ %8s %7s%@%@", "Hour KST", "Tokens", columns, "Change", "Tok/pp",
                  moreHeader, small ? @"" : @"   Sample")];
    NSRange range = [self window:count];
    if (!count) {
        [self add:Hint
             text:_model.length ? @"No hours for this model. Press m to switch."
                                : @"No local hours yet. Waiting for usage."];
        return;
    }
    Count peak = 0;
    for (int i = (int)range.location; i < (int)NSMaxRange(range); i++)
        peak = MAX(peak, rows[count - i - 1].total);
    for (int i = (int)range.location; i < (int)NSMaxRange(range); i++) {
        int j = count - i - 1;
        Hour r = rows[j];
        NSString *delta = valid(r) ? fmt(@"%.2fpp", quotaChange(r)) : @"-";
        NSString *parts =
            wide ? fmt(@"  %@ %8s", bar(r.total, peak, extra ? 12 : 10), number(matched(r)).UTF8String)
                 : @"";
        NSString *more = extra ? fmt(@" %8s %9s %9s", rate(rollingRate(rows, j)).UTF8String,
                                     number(r.cached).UTF8String, number(r.output).UTF8String)
                               : @"";
        [self row:i
             text:fmt(@"%@ %8s%@ %8s %7s%@%@", when(r.hour * 3600, "%m/%d %Hh"), number(r.total).UTF8String,
                      parts, delta.UTF8String, rate(perPoint(r)).UTF8String, more,
                      small ? @"" : fmt(@"   %@", sample(r)))];
    }
    Hour r = rows[count - 1 - _selected];
    if (_width < 70) {
        [self add:Hint text:fmt(@"%lld tokens  |  %@  %d/%d", r.total, sample(r), _selected + 1, count)];
        [self add:Hint
             text:fmt(@"In %@  Cache %@  Out %@", number(r.input), number(r.cached), number(r.output))];
        return;
    }
    [self add:Hint
         text:fmt(@"%@  %lld tokens  |  In %lld  Cache %lld  Out %lld",
                  when(r.hour * 3600, "%Y-%m-%d %H:00"), r.total, r.input, r.cached, r.output)];
    [self add:Hint
         text:fmt(@"Matched %lld  |  3h pooled %@ tok/pp  |  %d/%d", matched(r),
                  rate(rollingRate(rows, count - 1 - _selected)), _selected + 1, count)];
}
- (void)modelList:(BOOL)t3 {
    NSArray *items = t3 ? _summary[@"models"] : self.models;
    [self add:Header
         text:_width < 60 ? @"    Tokens  Model"
              : t3        ? @"    Tokens  Share             Provider / model"
                          : @"    Tokens  Share             Model   (Enter to filter)"];
    NSRange range = [self window:(int)items.count];
    if (!items.count) {
        [self add:Hint
             text:t3 ? @"No local T3 summary. Open Usage in T3 Code." : @"No local models recorded."];
        return;
    }
    Count total = t3 ? 0 : _totals[@""].longLongValue;
    if (t3)
        for (NSDictionary *item in items)
            total += [item[@"total"] longLongValue];
    for (int i = (int)range.location; i < (int)NSMaxRange(range); i++) {
        NSDictionary *item = t3 ? items[i] : nil;
        NSString *name = t3 ? fmt(@"%@ / %@", label(item[@"provider"]), label(item[@"model"])) : items[i];
        Count n = t3 ? [item[@"total"] longLongValue] : _totals[name].longLongValue;
        NSString *share = total > 0 ? fmt(@"%.1f%%", n * 100. / total) : @"-";
        NSString *title = name.length ? label(name) : @"All models";
        [self row:i
             text:_width < 60 ? fmt(@"%8s  %@", number(n).UTF8String, title)
                              : fmt(@"%8s %6s  %@  %@", number(n).UTF8String, share.UTF8String,
                                    bar(n, total, 9), title)];
    }
    if (t3)
        [self add:Hint text:@"Separate T3 snapshot"];
    else if (_width < 60)
        [self add:Hint
             text:fmt(@"%lld tokens  |  Enter to apply", _totals[items[_selected]].longLongValue)];
    else
        [self add:Hint
             text:fmt(@"%lld tokens  |  %@  |  Enter to apply", _totals[items[_selected]].longLongValue,
                      _selected ? label(items[_selected]) : @"All models")];
}
- (void)prepareScores {
    if (!_scores || _scores.inputs != _reports || _scores.failed != (_stats.errors > 0) ||
        ![_model isEqual:_scores.model] || _scores.now / 3600 != _now / 3600) {
        // Follow the newest row by default. Otherwise a refresh must not
        // change which observation the user is reading.
        ScorePeriod *anchor = nil;
        if ((_offset || _selected || _showSteps) && [_model isEqual:_scores.model]) {
            NSArray *items = _hourlyIndex ? [_scores hoursForDay:_offset] : _scores.days;
            if (_selected < (int)items.count)
                anchor = items[_selected];
        }
        _scores = scoreHistory(_reports, _provider, _five, _model, _now, _stats.errors > 0);
        if (anchor) {
            for (NSUInteger i = 0; i < _scores.days.count; i++) {
                Count start = _scores.days[i].start;
                if (anchor.start < start || anchor.start >= start + 24)
                    continue;
                if (_hourlyIndex) {
                    _offset = (int)i;
                    NSArray<ScorePeriod *> *hours = [_scores hoursForDay:i];
                    for (NSUInteger j = 0; j < hours.count; j++)
                        if (hours[j].start == anchor.start)
                            _selected = (int)j;
                } else
                    _selected = (int)i;
                break;
            }
        }
    }
    _offset = MIN(_offset, MAX(0, (int)_scores.days.count - 1));
}
- (void)intervals:(NSArray<ScorePeriod *> *)items {
    [self window:(int)items.count];
    if (!_count || _scores.failed || _model.length) {
        [self add:Hint
             text:_model.length    ? @"Select All models with m for intervals."
                  : _scores.failed ? @"Incomplete source data."
                                   : @"No completed active hours yet."];
        return;
    }
    ScorePeriod *d = items[_selected];
    NSRange steps = [_scores intervals:_steps forPeriod:d hourly:_hourlyIndex];
    _pageSize = MAX(1, _height - (int)_lines.count - 4);
    _stepOffset = MAX(0, MIN(_stepOffset, (int)steps.length - _pageSize));
    int end = MIN((int)steps.length, _stepOffset + _pageSize);
    NSString *date = when(d.start * 3600, _hourlyIndex ? "%Y-%m-%d %H:00" : "%Y-%m-%d");
    if (!steps.length) {
        [self add:Hint text:fmt(@"%@  |  No 1%% intervals", date)];
        return;
    }
    [self add:Header
         text:fmt(@"%@ KST  |  %d-%d of %lu", date, _stepOffset + 1, end, (unsigned long)steps.length)];
    BOOL wide = _width >= 79;
    [self add:Header
         text:wide ? @"  Quota %    Start - End (KST)        Total tokens     Tokens/1%  Notes"
                   : @"Quota %  End      Total   Tok/1%  Note"];
    const QuotaStep *a = _steps.bytes;
    for (int i = _stepOffset; i < end; i++) {
        QuotaStep r = a[NSMaxRange(steps) - 1 - i];
        double per = (double)r.total / r.points;
        BOOL avg = r.points > 1;
        NSString *used = fmt(@"%d>%d", r.used - r.points, r.used);
        NSString *note =
            fmt(@"%@%@%@", r.initial ? @"first " : @"", r.gap ? @"gap " : @"", avg ? @"avg" : @"");
        NSString *row;
        if (wide) {
            BOOL prior = (r.from / 3600000 + 9) / 24 != (r.to / 3600000 + 9) / 24;
            NSString *times = fmt(@"%@-%@", when(r.from / 1000, prior ? "%m/%d %H:%M" : "%H:%M:%S"),
                                  when(r.to / 1000, "%H:%M:%S"));
            row = fmt(@"  %-9s  %-20s  %14lld  %12.0f  %@", used.UTF8String, times.UTF8String, r.total, per,
                      note);
        } else {
            row = fmt(@"%-7s %@ %8s %8s  %@%@%@", used.UTF8String, when(r.to / 1000, "%H:%M"),
                      number(r.total).UTF8String, rate(per).UTF8String, r.initial ? @"*" : @"",
                      r.gap ? @"!" : @"", avg ? @"avg" : @"");
        }
        [self add:r.initial || r.gap ? Warning : Plain text:row];
    }
    [self add:Hint
         text:wide ? @"First may be partial. Gap > 30 min. Jumps use averages. Grouped by end time."
                   : @"* first  ! gap >30m  avg jump  KST"];
}
- (void)index {
    NSArray<ScorePeriod *> *items = _hourlyIndex ? [_scores hoursForDay:_offset] : _scores.days;
    if (_showSteps) {
        [self intervals:items];
        return;
    }
    if (_compareScores) {
        [self comparison];
        return;
    }
    NSString *unit = _hourlyIndex ? @"KST hour" : @"KST day";
    BOOL wide = _width >= 69;
    [self add:Header
         text:wide ? fmt(@"  %-10s  %13s  %12s  %8s  %7s  %7s", unit.UTF8String, "Tokens per 1%", "Total",
                         "Used", "Cover", "BS")
                   : fmt(@"  %-10s  %10s  %8s", unit.UTF8String, "Tokens/1%", "Used")];
    NSRange range = [self window:(int)items.count];
    if (!_count) {
        [self add:Hint text:@"No completed active hours yet."];
        return;
    }
    for (int i = (int)range.location; i < (int)NSMaxRange(range); i++) {
        ScorePeriod *d = items[i];
        NSString *day = when(d.start * 3600, _hourlyIndex ? "%H:00     " : "%Y-%m-%d");
        double pp = d.measured.points;
        NSString *used = !d.measured.hours || _scores.failed ? @"-"
                         : pp > 0 && pp < .01                ? @"<0.01%"
                                                             : fmt(@"%.2f%%", pp);
        NSString *value = rate(d.tokensPerPercent);
        NSString *bs = isfinite(d.score) ? fmt(@"%.1f", d.score) : @"Unrated";
        double coverage = d.raw ? 100. * d.measured.tokens / d.raw : 0;
        [self row:i
             text:wide ? fmt(@"%@  %13s  %12s  %8s  %6.1f%%  %7s", day, value.UTF8String,
                             number(d.raw).UTF8String, used.UTF8String, coverage, bs.UTF8String)
                       : fmt(@"%@  %10s  %8s", day, value.UTF8String, used.UTF8String)];
    }
    ScorePeriod *d = items[_selected];
    BOOL partial = d.measured.tokens < d.raw;
    NSString *mix = speedSummary(d);
    NSString *basis = !d.fast && !d.ultra ? @"Speed" : d.speedRequested ? @"Requested" : @"Reported";
    NSString *note = mix.length ? fmt(@"  |  %@  %@", basis, mix) : @"";
    NSString *summary = _scores.failed                  ? @"Incomplete source data."
                        : !d.measured.hours             ? @"No paired quota readings."
                        : !isfinite(d.tokensPerPercent) ? @"No measured quota change."
                        : partial ? fmt(@"%.0f tokens/1%%  |  Estimate", d.tokensPerPercent)
                                  : fmt(@"%.0f tokens/1%%  |  Average", d.tokensPerPercent);
    [self add:Hint
         text:wide ? fmt(@"%lld tokens   |   %lld covered   |   %d/%d hours measured", d.raw,
                         d.measured.tokens, d.measured.hours, d.active)
                   : fmt(@"%@ tokens   %.1f%% covered", number(d.raw),
                         d.raw ? 100. * d.measured.tokens / d.raw : 0)];
    if (note.length && summary.length + note.length <= (NSUInteger)_width)
        summary = [summary stringByAppendingString:note];
    [self add:partial ? Warning : Hint text:summary];
}
- (void)comparison {
    NSArray<ScorePeriod *> *items = _hourlyIndex ? [_scores hoursForDay:_offset] : _scores.days;
    NSString *unit = _hourlyIndex ? @"KST hour" : @"KST day";
    [self add:Header
         text:_width < 74 ? fmt(@"  %-10s  Index Level", unit.UTF8String)
                          : fmt(@"  %-10s  %5s %10s  %-10s %8s  %10s %7s", unit.UTF8String, "Index", "",
                                "Level", "Used pp", "Expected", "Cover")];
    NSRange range = [self window:(int)items.count];
    if (!_count) {
        [self add:Hint text:@"No completed active hours yet."];
        return;
    }
    for (int i = (int)range.location; i < (int)NSMaxRange(range); i++) {
        ScorePeriod *d = items[i];
        NSString *day = when(d.start * 3600, _hourlyIndex ? "%H:00     " : "%Y-%m-%d");
        if (d.status != ScoreReady) {
            [self row:i
                 text:_width < 60 ? fmt(@"%@  Unrated", day)
                                  : fmt(@"%@  Unrated   %@", day, scoreReason(d.status))];
            continue;
        }
        if (_width < 74) {
            [self row:i text:fmt(@"%@  %5.1f %@", day, d.score, scoreBand(d.score))];
            continue;
        }
        [self row:i
             text:fmt(@"%@  %5.1f %@  %-10s %8.2f  %10.2f %6.1f%%", day, d.score, bar(d.score, 100, 10),
                      scoreBand(d.score).UTF8String, d.actual, d.expected, d.coverage)];
    }
    ScorePeriod *d = items[_selected];
    NSString *sampleSize = _hourlyIndex ? fmt(@"%d prior hours", d.referenceHours)
                                        : fmt(@"%d matched hour%s", d.hours, d.hours == 1 ? "" : "s");
    BOOL adjusted = d.acceleratedTarget || d.acceleratedReference;
    NSString *speed =
        d.requestedTarget || d.requestedReference ? @"Speed adj. (request)" : @"Speed adjusted";
    if (d.speedSkipped)
        speed = fmt(@"%d h excluded (speed/plan)", d.speedSkipped);
    if (_width < 60) {
        [self add:Hint
             text:d.status == ScoreReady ? fmt(@"%.2f pp used  |  %.2f pp expected", d.actual, d.expected)
                                         : scoreReason(d.status)];
        [self add:Hint
             text:fmt(@"%@  |  %.1f%%", d.speedSkipped || adjusted ? speed : sampleSize, d.coverage)];
        return;
    }
    NSString *reference = d.speedSkipped || adjusted ? speed : fmt(@"%d reference days", d.referenceDays);
    [self add:Hint text:fmt(@"%@  |  %@  |  %.1f%% coverage", sampleSize, reference, d.coverage)];
    if (d.status == ScoreReady)
        [self add:Hint text:fmt(@"Rounding range %.1f-%.1f  |  %@", d.low, d.high, roundingStatus(d))];
    else if (d.tokens)
        [self add:Hint text:fmt(@"%.2f pp used  |  %.2f pp expected", d.actual, d.expected)];
}
- (void)resets {
    if (!_resets)
        _resets = boundaries(_reports[@""]);
    const Boundary *b = _resets.bytes;
    [self add:Header text:@"  Reset KST            Source"];
    NSRange range = [self window:(int)(_resets.length / sizeof(Boundary))];
    if (!_count) {
        [self add:Hint text:@"No reset boundaries in this account window."];
        return;
    }
    for (int i = (int)range.location; i < (int)NSMaxRange(range); i++) {
        Boundary x = b[_count - i - 1];
        [self row:i
             text:fmt(@"%c%@   %@", x.estimated ? '~' : ' ', when(x.at, "%Y-%m-%d %H:%M"),
                      originTitle(x.origin))];
    }
    Comparison c = compareReset(_reports[@""], b[_count - _selected - 1], _five ? 5 : 24, _now);
    [self add:Hint
         text:fmt(@"%dh each side  |  Before %@  After %@ tok/pp", c.hours, rate(pooledRate(c.before)),
                  rate(pooledRate(c.after)))];
    [self add:Hint text:@"Account-wide. ~ marks an estimated reset time."];
}
- (void)trends {
    int limit = _history.firstHour ? MAX(0, periodOffset(_now, _monthly, _history.firstHour)) : 0;
    _offset = MIN(limit, MAX(0, _offset));
    TrendReport *r = trendReport(_history, _now, _monthly, _offset, _provider, _model, _metric);
    [self add:Header
         text:_width < 63 ? fmt(@"%@ %@  %@  %@", _monthly ? @"Month" : @"Week",
                                when(r.current.start * 3600, "%m/%d"), metricName(_metric),
                                number(volumeFor(r.overall.current, _metric)))
                          : fmt(@"%@ of %@  |  %@  |  %@ tokens", _monthly ? @"Month" : @"Week",
                                when(r.current.start * 3600, "%Y-%m-%d"), metricName(_metric),
                                number(volumeFor(r.overall.current, _metric)))];
    int n = (int)((r.current.stop - r.current.start + 23) / 24);
    NSRange range = [self window:n];
    if (!n)
        [self add:Hint text:@"No completed hours in this period."];
    Count peak = 0;
    for (int i = 0; i < n; i++)
        peak = MAX(peak, volumeFor(r->days[i].current, _metric));
    for (int i = (int)range.location; i < (int)NSMaxRange(range); i++) {
        int j = n - 1 - i;
        Volume v = r->days[j].current;
        Count x = volumeFor(v, _metric);
        [self row:i
             text:fmt(@"%@ %10s  %@", when((r.current.start + 24 * j) * 3600, "%m/%d %a"),
                      v.events ? number(x).UTF8String : "-", bar(x, peak, MIN(_width - 24, 50)))];
    }
    [self add:Hint text:@"h/l period   d week/month   t metric"];
    [self add:Hint text:@"Closed hours only. - means no data."];
}
- (void)instructions {
    if (_height < 16) {
        for (NSString *line in @[
                 @"1-6 views    Tab / Shift-Tab provider", @"j/k row      h/l page or period",
                 @"g latest     G last row", @"m/M model    Enter apply model",
                 @"w quota      d index/trend period", @"s 1% steps   b BS score",
                 @"t metric     r refresh    q quit"
             ])
            [self add:Plain text:line];
        return;
    }
    for (NSString *s in @[
             @"1 Hours    2 Models    3 Bullshit Index", @"4 Resets   5 Trends    6 T3 snapshot",
             @"Tab / Shift-Tab   Change provider", @"Up / Down         Select row   (k / j)",
             @"Left / Right      Older / newer (h / l)", @"g / Home          Latest",
             @"m / M             Next / previous model", @"Enter             Apply selected model",
             @"w                 Weekly / five hours", @"d                 Index day/hour",
             @"s / b             1% intervals / score", @"d / t             Trend period / metric",
             @"r                 Refresh local records", @"? / q             Close help / quit"
         ])
        [self add:Plain text:s];
}
- (NSArray<TerminalLine *> *)linesForWidth:(int)width height:(int)height now:(Count)now {
    _width = MAX(1, width);
    _height = MAX(1, height);
    _now = now;
    _lines = [NSMutableArray array];
    BOOL t3 = _page == T3Page;
    BOOL trends = _page == TrendsPage;
    NSString *title =
        @[ @"Hours", @"Models", @"Bullshit Index", @"Reset history", @"Usage trends", @"Models" ][_page];
    BOOL index = _page == IndexPage && _provider != GeminiCLI;
    if (index && _hourlyIndex && !_help)
        title = @"Hourly index";
    if (index && _showSteps)
        title = @"1% intervals";
    [self add:Title
         text:_width < 50 ? fmt(@"TBT  /  %@  /  %@", t3 ? @"T3 Code" : providerName(_provider),
                                _help ? @"Help" : title)
                          : fmt(@"Token BS Tracker  /  %@  /  %@",
                                t3 ? @"T3 Code" : providerName(_provider), _help ? @"Help" : title)];
    if (_width < 39 || _height < 10) {
        [self add:Hint text:@"Resize to 40 x 10    q quit"];
    } else if (_help) {
        [self instructions];
    } else {
        [self add:Hint
             text:_width >= 63 ? @"1 Hours   2 Models   3 Index   4 Resets   5 Trends   6 T3"
                               : @"1 Hr 2 Model 3 BS 4 Reset 5 Trend 6 T3"];
        BOOL ready = t3 ? _summary != nil : trends ? _history != nil : _reports != nil;
        if (!ready) {
            [self add:Hint text:trends ? @"Indexing local history..." : @"Reading local records..."];
        } else {
            int errors = trends ? _history.errors : (t3 ? 0 : _stats.errors);
            NSString *filter = _page == ModelsPage || _page == ResetsPage ? @"All models"
                               : _model.length                            ? label(_model)
                                                                          : @"All models";
            NSString *status = t3 ? fmt(@"%@  %@ to %@", label(_summary[@"displayTime"]),
                                        label(_summary[@"since"]), label(_summary[@"until"]))
                                  : fmt(@"%@  |  %@%@  |  KST", filter,
                                        trends ? @"Closed hours" : fmt(@"%d files", _stats.files),
                                        _loading ? @"  Updating" : @"");
            if (index) {
                [self prepareScores];
                if (_hourlyIndex && _scores.days.count)
                    status = fmt(@"%@ KST  |  %@", when(_scores.days[_offset].start * 3600, "%Y-%m-%d"), filter);
            }
            if (t3 && !_summary.count)
                status = @"Local snapshot unavailable";
            [self add:errors ? Warning : Plain
                 text:errors ? fmt(@"Incomplete data (%d errors)  |  %@", errors, status) : status];
            if (!t3 && !trends && _provider != GeminiCLI) {
                Reading r = _five ? _stats.shortTerm : _stats.weekly;
                NSString *window = _five ? @"5-hour" : @"Weekly";
                [self add:Header
                     text:r.seen && _width < 77 ? fmt(@"%@  %.2f%%  |  Sample %@", window, r.used,
                                                      when(r.seen, "%m/%d %H:%M"))
                          : r.seen ? fmt(@"%@  %.2f%% used   %@  Sample %@  Reset %@", window, r.used,
                                         bar(r.used, 100, 12), when(r.seen, "%m/%d %H:%M"),
                                         r.reset ? when(r.reset, "%m/%d %H:%M") : @"-")
                                   : fmt(@"%@  |  No quota readings", window)];
            }
            if (_provider == GeminiCLI && (_page == IndexPage || _page == ResetsPage))
                [self add:Hint text:@"Gemini CLI records tokens only."];
            else
                switch (_page) {
                case HoursPage:
                    [self hours];
                    break;
                case ModelsPage:
                    [self modelList:NO];
                    break;
                case IndexPage:
                    [self index];
                    break;
                case ResetsPage:
                    [self resets];
                    break;
                case TrendsPage:
                    [self trends];
                    break;
                case T3Page:
                    [self modelList:YES];
                    break;
                }
        }
    }
    if ((int)_lines.count >= _height)
        [_lines removeObjectsInRange:NSMakeRange(_height - 1, _lines.count - _height + 1)];
    while ((int)_lines.count < _height - 1)
        [self add:Plain text:@""];
    [self
         add:Hint
        text:_help                 ? @"? back    q quit"
             : index && _showSteps ? @"s back   j/k scroll   h/l page   q quit"
             : index && _hourlyIndex
                 ? (_width >= 72 ? @"d Daily   s 1% steps   b metric   h/l day   j/k hour   ? help   q quit"
                                 : @"d Daily  s 1%  b metric  h/l day  ?  q")
             : index
                 ? (_width >= 72 ? @"d Hourly   s 1% steps   b metric   j/k day   m model   ? help   q quit"
                                 : @"d Hourly  s 1%  b metric  j/k day  ?  q")
             : _width >= 78
                 ? @"Tab provider   m model   w window   Arrows browse   r refresh   ? help   q quit"
                 : @"Tab source  m model  w 5h  ? help  q"];
    return _lines;
}
@end
