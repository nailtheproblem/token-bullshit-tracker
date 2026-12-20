#import "Trends.h"
#include <time.h>

@implementation ModelTrend
@end
@implementation TrendReport
@end

Count volumeFor(Volume v, TrendMetric metric) {
    switch (metric) {
    case LessCache:
        return v.input + v.output;
    case InputVolume:
        return v.input;
    case CacheVolume:
        return v.cached;
    case OutputVolume:
        return v.output;
    case TotalVolume:
        return v.input + v.cached + v.output;
    }
}
NSString *metricName(TrendMetric metric) {
    return
        @[ @"All tokens", @"Excluding cache reads", @"Input & writes", @"Cache reads", @"Output" ][metric];
}
static struct tm localHour(Count hour) {
    time_t t = (hour + 9) * 3600;
    struct tm tm = {0};
    gmtime_r(&t, &tm);
    return tm;
}

// A week starts Monday at midnight KST. Do calendar arithmetic in shifted UTC
// so the machine's location and daylight saving rules never affect a bucket.
TrendPeriod trendPeriod(Count now, BOOL monthly, int offset) {
    Count currentHour = now / 3600;
    struct tm date = localHour(currentHour);
    Count start, end;
    if (monthly) {
        date.tm_hour = 0;
        date.tm_mday = 1;
        date.tm_mon -= offset;
        start = timegm(&date) / 3600 - 9;
        date.tm_mon++;
        end = timegm(&date) / 3600 - 9;
    } else {
        start = currentHour - date.tm_hour - ((date.tm_wday + 6) % 7) * 24 - offset * 168LL;
        end = start + 168;
    }
    return (TrendPeriod){start, MAX(start, MIN(end, currentHour)), end};
}
int periodOffset(Count now, BOOL monthly, Count hour) {
    if (monthly) {
        struct tm current = localHour(now / 3600), past = localHour(hour);
        return (current.tm_year - past.tm_year) * 12 + current.tm_mon - past.tm_mon;
    }
    Count diff = trendPeriod(now, NO, 0).start - hour;
    return diff >= 0 ? (int)((diff + 167) / 168) : (int)(diff / 168);
}
BOOL comparable(TrendReport *r) {
    // Completed months are full calendar totals even when their lengths differ.
    // A month-to-date that outlasts its predecessor has no equal-time baseline.
    return !r.incomplete && (r.current.stop == r.current.end ||
                             r.current.stop - r.current.start == r.previous.stop - r.previous.start);
}
double volumeChange(TrendPair pair, TrendMetric metric) {
    Count before = volumeFor(pair.previous, metric), after = volumeFor(pair.current, metric);
    if (!pair.current.events || !pair.previous.events || !before)
        return NAN;
    return (after - before) * 100. / before;
}
double dailyPace(Volume v, TrendMetric metric, TrendPeriod p) {
    return v.events && p.stop > p.start ? volumeFor(v, metric) * 24. / (p.stop - p.start) : NAN;
}
static void addPair(TrendPair *total, TrendPair pair) {
    addVolume(&total->current, pair.current);
    addVolume(&total->previous, pair.previous);
}
TrendReport *trendReport(History *history, Count now, BOOL monthly, int offset, NSInteger filter,
                         NSString *model, TrendMetric metric) {
    TrendReport *r = [TrendReport new];
    r.filter = filter;
    r.model = model ?: @"";
    r.metric = metric;
    r.monthly = monthly;
    r.incomplete =
        filter == AllSources ? history.errors > 0 : (history.failedSources & (1u << filter)) != 0;
    r.offset = offset;
    r.maxOffset = history.firstHour ? MAX(0, periodOffset(now, monthly, history.firstHour)) : 0;
    TrendPeriod current = trendPeriod(now, monthly, offset);
    TrendPeriod previous = trendPeriod(now, monthly, offset + 1);
    if (current.stop != current.end)
        previous.stop = MIN(previous.end, previous.start + current.stop - current.start);
    r.current = current;
    r.previous = previous;
    r.oldestColumn = MAX(TrendPeriods - 1, offset + TrendPeriods / 2);
    for (int i = 0; i < TrendPeriods; ++i)
        r->columns[i].period = trendPeriod(now, monthly, r.oldestColumn - i);
    NSMutableArray<ModelTrend *> *models = [NSMutableArray array];
    int firstWeekday = (localHour(current.start).tm_wday + 6) % 7;
    TrendPair overall = {0};
    for (HistorySeries *group in history.series) {
        if ((filter != AllSources && group.source != filter) ||
            (model.length && ![model isEqual:group.model]))
            continue;
        TrendPair pair = {0};
        const HistoryRow *rows = group.rows.bytes;
        int column = 0;
        for (NSUInteger i = 0; i < group.rows.length / sizeof(HistoryRow); i++) {
            Count hour = rows[i].hour;
            if (hour >= now / 3600)
                break;
            if (!r.firstHour || hour < r.firstHour)
                r.firstHour = hour;
            if (hour > r.lastHour)
                r.lastHour = hour;
            Volume v = rows[i].volume;
            while (column < TrendPeriods && hour >= r->columns[column].period.end)
                column++;
            if (column < TrendPeriods && hour >= r->columns[column].period.start)
                addVolume(&r->columns[column].volume, v);
            if (hour >= current.start && hour < current.stop) {
                int h = (int)(hour - current.start);
                addVolume(&pair.current, v);
                addVolume(&r->hours[h].current, v);
                addVolume(&r->days[h / 24].current, v);
                addVolume(&r->heat[(firstWeekday + h / 24) % 7][h % 24], v);
            } else if (hour >= previous.start && hour < previous.stop) {
                int h = (int)(hour - previous.start);
                addVolume(&pair.previous, v);
                addVolume(&r->hours[h].previous, v);
                addVolume(&r->days[h / 24].previous, v);
            }
        }
        if (!pair.current.events && !pair.previous.events)
            continue;
        addPair(&overall, pair);
        addPair(&r->sources[group.source], pair);
        ModelTrend *entry = [ModelTrend new];
        entry.source = group.source;
        entry.model = group.model;
        entry.pair = pair;
        [models addObject:entry];
    }
    r.overall = overall;
    [models sortUsingComparator:^NSComparisonResult(ModelTrend *a, ModelTrend *b) {
        Count x = volumeFor(a.pair.current, metric), y = volumeFor(b.pair.current, metric);
        if (x != y)
            return x > y ? NSOrderedAscending : NSOrderedDescending;
        if (a.source != b.source)
            return a.source < b.source ? NSOrderedAscending : NSOrderedDescending;
        return [a.model compare:b.model];
    }];
    r.models = models;
    return r;
}

// Keep an absent observation distinct from zero usage of a component in a
// recorded event. Export full integers and use the selection only for deltas.
static NSString *kstHour(Count hour) {
    struct tm tm = localHour(hour);
    char text[32];
    strftime(text, sizeof text, "%Y-%m-%d %H:00", &tm);
    return [NSString stringWithUTF8String:text];
}
static NSString *measure(Volume v, TrendMetric metric) {
    if (!v.events)
        return @",,,,,,";
    return [NSString stringWithFormat:@"%lld,%lld,%lld,%lld,%lld,%lld,%lld", volumeFor(v, metric),
                                      volumeFor(v, TotalVolume), v.input, v.cached, v.output,
                                      volumeFor(v, LessCache), v.events];
}
static NSString *csvDecimal(double n) {
    return isfinite(n) ? [NSString stringWithFormat:@"%.6f", n] : @"";
}
static void exportPair(NSMutableString *out, TrendReport *r, NSString *scope, NSString *source,
                       NSString *model, TrendPair pair, TrendPeriod a, TrendPeriod b) {
    BOOL detail = [scope isEqual:@"day"] || [scope isEqual:@"hour"];
    BOOL hasA = !detail || a.start < a.stop, hasB = !detail || b.start < b.stop;
    BOOL paired = pair.current.events && pair.previous.events && !r.incomplete &&
                  (detail ? a.stop - a.start == b.stop - b.start : comparable(r));
    NSString *diff = paired ? [NSString stringWithFormat:@"%lld", volumeFor(pair.current, r.metric) -
                                                                      volumeFor(pair.previous, r.metric)]
                            : @"";
    [out appendFormat:@"%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%d\n",
                      r.monthly ? @"month" : @"week", scope, csvQuoted(source), csvQuoted(model),
                      metricName(r.metric), hasA ? kstHour(a.start) : @"", hasA ? kstHour(a.stop) : @"",
                      hasB ? kstHour(b.start) : @"", hasB ? kstHour(b.stop) : @"",
                      measure(pair.current, r.metric), measure(pair.previous, r.metric), diff,
                      paired ? csvDecimal(volumeChange(pair, r.metric)) : @"",
                      csvDecimal(dailyPace(pair.current, r.metric, a)),
                      csvDecimal(dailyPace(pair.previous, r.metric, b)),
                      r.firstHour ? kstHour(r.firstHour) : @"", r.lastHour ? kstHour(r.lastHour) : @"",
                      r.incomplete];
}
NSString *trendCSV(TrendReport *r, TrendDetail detail) {
    NSMutableString *s =
        [@"period,scope,provider,model,metric,start_kst,end_exclusive_kst,prior_start_kst,"
          "prior_end_exclusive_kst,value,total,input_and_writes,cached,output,excluding_cache,events,"
          "prior_value,prior_total,prior_input_and_writes,prior_cached,prior_output,prior_excluding_cache,"
          "prior_events,delta,change_percent,per_24h,prior_per_24h,first_recorded_kst,last_recorded_kst,"
          "source_error\n" mutableCopy];
    NSString *source = r.filter == AllSources ? @"" : providerName(r.filter);
    if (detail == PeriodDetail) {
        exportPair(s, r, @"selection", source, r.model, r.overall, r.current, r.previous);
        for (int i = 0; i < SourceCount; i++) {
            TrendPair p = r->sources[i];
            if (p.current.events || p.previous.events)
                exportPair(s, r, @"provider", providerName(i), r.model, p, r.current, r.previous);
        }
        for (ModelTrend *m in r.models)
            exportPair(s, r, @"model", providerName(m.source), m.model, m.pair, r.current, r.previous);
    } else {
        int step = detail == DayDetail ? 24 : 1;
        Count length = MAX(r.current.stop - r.current.start, r.previous.stop - r.previous.start);
        for (int h = 0; h < length; h += step) {
            @autoreleasepool {
                TrendPeriod a = r.current, b = r.previous;
                a.start += h;
                b.start += h;
                a.stop = MIN(a.stop, a.start + step);
                b.stop = MIN(b.stop, b.start + step);
                TrendPair pair = step == 1 ? r->hours[h] : r->days[h / 24];
                exportPair(s, r, step == 1 ? @"hour" : @"day", source, r.model, pair, a, b);
            }
        }
    }
    return s;
}
