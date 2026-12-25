#import "BullshitIndex.h"

@implementation ScoreMatch
@end
@interface ScorePeriod ()
@property NSRange targetRange, referenceRange;
@end
@implementation ScorePeriod
- (double)tokensPerPercent {
    return self.status == SourceFailure || _measured.points <= 0 ? NAN : _raw / _measured.points;
}
@end

@interface ScoreRecord : NSObject
@property NSData *data;
@property NSUInteger index;
@property BOOL interruptedByReset;
@property double priorPeak;
@property (readonly) Hour row;
@property NSString *model;
@end
@implementation ScoreRecord
- (Hour)row {
    Hour row = ((const Hour *)_data.bytes)[_index];
    if (_interruptedByReset)
        row.flags |= Reset;
    return row;
}
@end

@interface ScoreHistory ()
@property NSArray<ScoreRecord *> *records;
@end

static Count midnight(Count hour) {
    return (hour + 9) / 24 * 24 - 9;
}
double excessShare(double actual, double expected) {
    if (!isfinite(actual) || !isfinite(expected) || actual < 0 || expected < 0)
        return NAN;
    if (actual <= expected)
        return 0;
    double value = 100. * (actual - expected) / actual;
    // Keep exact band boundaries stable after floating-point aggregation.
    double edge = round(value / 20.) * 20.;
    return fabs(value - edge) < 1e-10 ? edge : value;
}
int severity(double score) {
    return isfinite(score) && score >= 0 ? MIN(4, (int)floor(score / 20.)) : -1;
}
NSString *scoreBand(double score) {
    int level = severity(score);
    return level < 0 ? @"Unrated" : @[ @"Low", @"Elevated", @"High", @"Very high", @"Extreme" ][level];
}
NSString *scoreReason(ScoreStatus status) {
    return @[
        @"Measured", @"No aligned single-model hours", @"Limited reference history",
        @"Fewer than 3 matched hours", @"Less than 50% token coverage", @"Expected usage below 3 pp",
        @"Incomplete source data", @"Expected usage below 1 pp"
    ][status];
}

NSString *roundingStatus(ScorePeriod *day) {
    if (!day || !isfinite(day.score))
        return @"";
    if (day.score == 0)
        return @"No excess";
    if (day.low == 0)
        return @"Inconclusive";
    if (severity(day.low) < severity(day.score))
        return @"Lower level possible";
    return @"Level holds";
}

// The monitor also emits changes in the current, unscored hour. Ignore those
// while preserving late-arriving markers for a reset in an earlier hour.
static NSUInteger closedLength(NSData *data, Count cutoff, Count *marker) {
    NSUInteger n = data.length / sizeof(Hour);
    const Hour *rows = data.bytes;
    while (n && rows[n - 1].hour >= cutoff) {
        Hour r = rows[--n];
        Count at = r.deferredReset ?: r.boundary;
        if (at && at < cutoff * 3600)
            *marker = at;
    }
    return n * sizeof(Hour);
}
BOOL sameClosedReports(Reports *old, Reports *current, Count now) {
    if (old == current)
        return YES;
    if (!old || !current || old.count != current.count)
        return NO;
    for (NSString *name in old) {
        NSData *a = old[name], *b = current[name];
        if (!b)
            return NO;
        if (a == b)
            continue;
        Count first = 0, second = 0;
        NSUInteger size = closedLength(a, now / 3600, &first);
        if (size != closedLength(b, now / 3600, &second) || first != second ||
            (size && memcmp(a.bytes, b.bytes, size)))
            return NO;
    }
    return YES;
}

// The numerator is the endpoint change. Flat hours add volume and stay in
// both pools. Shared endpoints cancel once per contiguous run.
static void addHour(ScorePool *p, Hour r, BOOL newDay) {
    p->tokens += matched(r);
    p->cached += r.cached - r.unpairedCached;
    p->output += r.output - r.unpairedOutput;
    p->points += r.last - r.first;
    p->hours++;
    p->dips += !!(r.flags & Reversal);
    p->runs += !r.startMS || p->endMS != r.startMS;
    p->endMS = r.endMS;
    p->days += newDay;
}
static ScorePool collect(NSArray<ScoreRecord *> *records, BOOL noDips) {
    ScorePool p = {0};
    Count lastDay = -1;
    for (ScoreRecord *record in records) {
        Hour h = record.row;
        if (noDips && (h.flags & Reversal))
            continue;
        Count day = midnight(h.hour);
        addHour(&p, h, lastDay != day);
        lastDay = day;
    }
    return p;
}

// Compare shares of matched work, independent of the observed quota change.
// Products fit exactly in 128 bits for nonnegative 64-bit counts.
static BOOL closeShare(Count a, Count totalA, Count b, Count totalB, int tolerance) {
    __int128 x = (__int128)a * totalB, y = (__int128)b * totalA;
    if (MAX(x, y) > 2 * MIN(x, y))
        return NO;
    // |x - y| / (totalA * totalB) <= tolerance / 100. The supported
    // tolerances divide 100, so integer division preserves the exact test.
    return MAX(x, y) - MIN(x, y) <= (__int128)totalA * totalB / (100 / tolerance);
}
static BOOL similar(ScorePool today, Hour h) {
    Count tokens = matched(h);
    return closeShare(today.tokens - today.cached, today.tokens, tokens - (h.cached - h.unpairedCached),
                      tokens, 5) &&
           closeShare(today.output, today.tokens, h.output - h.unpairedOutput, tokens, 1);
}

static BOOL eligible(ScoreRecord *record) {
    Hour h = record.row;
    return record.model.length && ![record.model isEqual:@"Unknown"] && matched(h) > 0 && h.startMS > 0 &&
           h.endMS > h.startMS;
}
static BOOL supported(ScorePool ref) {
    return ref.days >= MinimumPeerDays && ref.hours >= MinimumPeerHours &&
           ref.points + 1e-9 >= MinimumPeerPoints;
}
static double expectation(ScorePool target, ScorePool ref) {
    return ref.tokens ? (double)target.tokens / ref.tokens * ref.points : NAN;
}

// Keep account quota out of mixed-model hours. A model may only claim an
// account observation when it owns all of that hour's token activity.
static NSArray<ScoreRecord *> *recordsFor(Reports *reports, NSString *filter, Count now,
                                          NSData *markers) {
    // A scheduled reset can first be observed in a later (even still open)
    // hour, or under another model. Exclude the split hour from both pools
    // and the exported evidence without changing the shared input rows.
    const Boundary *points = markers.bytes;
    NSMutableIndexSet *split = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < markers.length / sizeof(Boundary); i++) {
        Count at = points[i].at;
        if (at > 0 && at % 3600)
            [split addIndex:at / 3600];
    }
    NSMutableDictionary<NSNumber *, NSString *> *owners = [NSMutableDictionary dictionary];
    if (!filter.length) {
        for (NSString *name in reports) {
            if (!name.length)
                continue;
            NSData *data = reports[name];
            const Hour *rows = data.bytes;
            for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++)
                if (rows[i].total && !(rows[i].flags & Mixed))
                    owners[@(rows[i].hour)] = name;
        }
    }
    NSMutableArray *records = [NSMutableArray array];
    NSData *data = reports[filter ?: @""];
    const Hour *rows = data.bytes;
    // Walk account hours once, including hours hidden by a model filter.
    // A stale drop across an hour or midnight must not charge a recovery twice.
    NSData *account = reports[@""];
    const Hour *all = account.bytes;
    NSUInteger next = 0;
    Count deadline = 0;
    double peak = 0;
    for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++) {
        Hour h = rows[i];
        if (h.hour >= now / 3600 || h.total <= 0)
            continue;
        while (next < account.length / sizeof(Hour) && all[next].hour < h.hour) {
            Hour prior = all[next++];
            if (!prior.reset)
                continue;
            if (prior.boundary || llabs(prior.reset - deadline) > 90 || prior.endMS / 1000 >= deadline)
                peak = 0;
            deadline = prior.reset;
            if (matched(prior) && prior.last > prior.first && ![split containsIndex:prior.hour])
                peak = MAX(peak, prior.last);
        }
        ScoreRecord *r = [ScoreRecord new];
        if (h.reset && !h.boundary && llabs(h.reset - deadline) <= 90 && h.endMS / 1000 < deadline)
            r.priorPeak = peak;
        r.model = filter.length ? filter : (owners[@(h.hour)] ?: @"");
        r.data = data;
        r.index = i;
        r.interruptedByReset = [split containsIndex:h.hour];
        [records addObject:r];
    }
    return records;
}

static ScorePeriod *evaluate(ScoreHistory *history, NSRange rows, NSRange reference, BOOL hourly) {
    NSArray<ScoreRecord *> *records = history.records;
    ScorePeriod *d = [ScorePeriod new];
    Count hour = records[rows.location].row.hour;
    Count start = midnight(hour);
    d.start = hourly ? hour : start;
    d.partial = !hourly && start + 24 > history.now / 3600;
    d.targetRange = rows;
    d.referenceRange = reference;
    d.active = (int)rows.length;
    d.score = d.low = d.high = d.omitLow = d.omitHigh = d.noDips = d.noCache = NAN;
    NSMutableDictionary<NSString *, NSMutableArray<ScoreRecord *> *> *work =
        [NSMutableDictionary dictionary];
    Pool measured = {0};
    for (NSUInteger i = rows.location; i < NSMaxRange(rows); i++) {
        ScoreRecord *r = records[i];
        Hour h = r.row;
        d.raw += h.total;
        // Include flat readings in the daily pool and use the account's
        // all-model record once, even if no single model owns this hour.
        Count paired = matched(h);
        if (paired && h.startMS > 0 && h.endMS > h.startMS) {
            measured.hours++;
            measured.tokens += paired;
            measured.points += MAX(0., h.last - MAX(h.first, r.priorPeak));
        }
        if (!eligible(r))
            continue;
        if (!work[r.model])
            work[r.model] = [NSMutableArray array];
        [work[r.model] addObject:r];
    }
    d.measured = measured;
    NSMutableArray *matches = [NSMutableArray array];
    double actualLow = 0, actualHigh = 0, expectedLow = 0, expectedHigh = 0;
    double cleanActual = 0, cleanExpected = 0, uncachedExpected = 0;
    double leaveOut[ReferenceDays] = {0};
    unsigned used = 0;
    for (NSString *model in [work.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        ScoreMatch *m = [ScoreMatch new];
        m.model = model;
        ScorePool target = collect(work[model], NO);
        m.target = target;
        ScorePool byDay[ReferenceDays] = {0};
        NSMutableArray *peers = [NSMutableArray array];
        for (NSUInteger i = reference.location; i < NSMaxRange(reference); i++) {
            ScoreRecord *r = records[i];
            if (![r.model isEqual:model] || !eligible(r) || !similar(target, r.row))
                continue;
            [peers addObject:r];
            int lag = (int)((start - midnight(r.row.hour)) / 24) - 1;
            addHour(&byDay[lag], r.row, NO);
        }
        ScorePool ref = collect(peers, NO);
        m.reference = ref;
        m.supported = supported(ref);
        [matches addObject:m];
        if (!m.supported)
            continue;
        d.supportedModels++;
        d.tokens += target.tokens;
        d.hours += target.hours;
        d.dips += target.dips;
        d.referenceHours += ref.hours;
        m.expected = expectation(target, ref);
        d.expected += m.expected;
        d.actual += target.points;
        double scale = (double)target.tokens / ref.tokens;
        actualLow += fmax(0, target.points - target.runs);
        actualHigh += target.points + target.runs;
        expectedLow += scale * fmax(0, ref.points - ref.runs);
        expectedHigh += scale * (ref.points + ref.runs);
        // Sensitivities hold the set of comparable models and peer assignments fixed.
        ScorePool ct = collect(work[model], YES), cr = collect(peers, YES);
        cleanActual += ct.points;
        cleanExpected += ct.tokens && cr.points > 0 ? expectation(ct, cr) : NAN;
        uncachedExpected +=
            ref.tokens > ref.cached && target.tokens > target.cached
                ? (double)(target.tokens - target.cached) / (ref.tokens - ref.cached) * ref.points
                : NAN;
        for (int j = 0; j < ReferenceDays; j++) {
            if (byDay[j].hours)
                used |= 1u << j;
            leaveOut[j] += (double)target.tokens / (ref.tokens - byDay[j].tokens) *
                           fmax(0, ref.points - byDay[j].points);
        }
    }
    d.matches = matches;
    d.referenceDays = __builtin_popcount(used);
    d.coverage = d.raw ? 100. * d.tokens / d.raw : 0;
    double minimum = hourly ? MinimumHourlyExposure : MinimumExposure;
    d.status = history.failed                            ? SourceFailure
               : !matches.count                          ? MissingReadings
               : !d.supportedModels                      ? ShortReference
               : !hourly && d.hours < MinimumTargetHours ? FewHours
               : d.coverage < MinimumCoverage            ? LowCoverage
               : d.expected + 1e-9 < minimum             ? (hourly ? LowHourlyExposure : LowExposure)
                                                         : ScoreReady;
    if (d.status == ScoreReady) {
        d.score = excessShare(d.actual, d.expected);
        d.low = excessShare(actualLow, expectedHigh);
        d.high = excessShare(actualHigh, expectedLow);
        d.noDips = excessShare(cleanActual, cleanExpected);
        d.noCache = excessShare(d.actual, uncachedExpected);
        for (int j = 0; j < ReferenceDays; j++) {
            if (!(used & (1u << j)))
                continue;
            double score = excessShare(d.actual, leaveOut[j]);
            d.omitLow = fmin(d.omitLow, score);
            d.omitHigh = fmax(d.omitHigh, score);
        }
    }
    return d;
}

@implementation ScoreHistory {
    NSUInteger _cachedDay;
    NSArray<ScorePeriod *> *_hours;
}
- (NSRange)intervals:(NSData *)steps forPeriod:(ScorePeriod *)period hourly:(BOOL)hourly {
    if (_failed || _model.length || !period)
        return NSMakeRange(0, 0);
    Count end = MIN(_now / 3600, period.start + (hourly ? 1 : 24));
    return stepRange(steps, period.start, end);
}
- (NSArray<ScorePeriod *> *)hoursForDay:(NSUInteger)index {
    if (index >= _days.count)
        return @[];
    if (_hours && index == _cachedDay)
        return _hours;
    ScorePeriod *day = _days[index];
    NSRange rows = day.targetRange;
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:rows.length];
    for (NSUInteger i = NSMaxRange(rows); i > rows.location; i--) {
        // The target is just this hour. The peer window still ends at KST
        // midnight, so other hours of the same day can never change its score.
        @autoreleasepool {
            ScorePeriod *hour = evaluate(self, NSMakeRange(i - 1, 1), day.referenceRange, YES);
            hour.resets = !!(day.resetMask & (1u << (hour.start - day.start)));
            [result addObject:hour];
        }
    }
    _cachedDay = index;
    _hours = [result copy];
    return _hours;
}
@end

ScoreHistory *scoreHistory(Reports *reports, Provider provider, BOOL five, NSString *model, Count now,
                           BOOL failed) {
    ScoreHistory *history = [ScoreHistory new];
    history.provider = provider;
    history.five = five;
    history.model = model ?: @"";
    history.now = now;
    history.failed = failed;
    NSData *markers = boundaries(reports[@""]);
    NSArray<ScoreRecord *> *records = recordsFor(reports, model, now, markers);
    history.inputs = reports;
    history.records = records;
    const Boundary *points = markers.bytes;
    NSUInteger next = 0, count = markers.length / sizeof(Boundary);
    NSMutableArray *result = [NSMutableArray array];
    for (NSUInteger i = 0, begin = 0; i < records.count;) {
        @autoreleasepool {
            Count start = midnight(records[i].row.hour);
            while (begin < i && records[begin].row.hour < start - ReferenceDays * 24)
                begin++;
            NSUInteger first = i;
            while (i < records.count && records[i].row.hour < start + 24)
                i++;
            ScorePeriod *d = evaluate(history, NSMakeRange(first, i - first),
                                      NSMakeRange(begin, first - begin), NO);
            while (next < count && points[next].at / 3600 < start + 24) {
                Count hour = points[next].at / 3600;
                if (hour >= start && hour < now / 3600) {
                    d.resets++;
                    d.resetMask |= 1u << (hour - start);
                }
                next++;
            }
            [result addObject:d];
        }
    }
    history.days = result.reverseObjectEnumerator.allObjects;
    return history;
}

static NSString *scoreValue(double d) {
    return isfinite(d) ? [NSString stringWithFormat:@"%.10f", d] : @"";
}
NSString *scoreCSV(ScoreHistory *history, ScoreExport format) {
    NSString *provider = providerName(history.provider), *window = history.five ? @"5h" : @"weekly";
    NSString *prefix =
        [NSString stringWithFormat:@"%@,%@,%@,%lld,%d", csvQuoted(provider), window,
                                   csvQuoted(history.model), history.now / 3600, history.failed];
    NSMutableString *s = [@"provider,window,model_filter,closed_before_hour_utc,source_error," mutableCopy];
    if (format == HourlyEvidence) {
        [s appendString:
                @"day_kst,hour_utc,model,raw_tokens,unpaired,matched_tokens,matched_cached,matched_output,"
                 "first_pp,last_pp,start_ms,end_ms,flags_mask,prior_peak_pp\n"];
        for (ScoreRecord *r in history.records) {
            @autoreleasepool {
                Hour h = r.row;
                Count tokens = matched(h);
                [s appendFormat:@"%@,%@,%lld,%@,%lld,%lld,%lld,%lld,%lld,%.17g,%.17g,%lld,%lld,%d,%.17g\n",
                                prefix, stamp(h.hour * 3600, @"yyyy-MM-dd"), h.hour, csvQuoted(r.model),
                                h.total, h.unpaired, tokens, tokens ? h.cached - h.unpairedCached : 0,
                                tokens ? h.output - h.unpairedOutput : 0, h.first, h.last, h.startMS,
                                h.endMS, h.flags, r.priorPeak];
            }
        }
        return s;
    }
    BOOL hourly = format == HourlyScores;
    [s appendString:hourly ? @"day_kst,hour_kst,hour_utc," : @"day_kst,"];
    [s appendString:@"to_date,score,level,status,raw_tokens,scored_tokens,coverage_percent,"
                     "active_hours,scored_hours,dip_hours,models,reference_hours,reference_days,"
                     "observed_pp,expected_pp,relative_drain_percent,rounding_low,rounding_high,"
                     "omit_day_low,omit_day_high,no_dips_score,no_cache_score,resets,rounding_status,"
                     "tokens_per_1pct,measured_pp,measured_tokens,measured_hours\n"];
    for (NSUInteger i = 0; i < history.days.count; i++) {
        @autoreleasepool {
            NSArray *periods = hourly ? [history hoursForDay:i] : @[ history.days[i] ];
            for (ScorePeriod *d in periods) {
                NSString *period = stamp(d.start * 3600, @"yyyy-MM-dd");
                if (hourly)
                    period = [NSString stringWithFormat:@"%@,%02lld:00,%lld", period,
                                                        (d.start + 9) % 24, d.start];
                [s appendFormat:@"%@,%@,%d,%@,%@,%@,%lld,%lld,%@,%d,%d,%d,%d,%d,%d,%@,%@,%@,%@,%@,%@,%@,%@,"
                                @"%@,%d,%@,",
                                prefix, period, d.partial, scoreValue(d.score),
                                isfinite(d.score) ? @(severity(d.score) + 1) : @"", scoreReason(d.status),
                                d.raw, d.tokens, scoreValue(d.coverage), d.active, d.hours, d.dips,
                                d.supportedModels, d.referenceHours, d.referenceDays,
                                d.tokens ? scoreValue(d.actual) : @"",
                                d.tokens ? scoreValue(d.expected) : @"",
                                d.status == ScoreReady ? scoreValue(100 * (d.actual / d.expected - 1))
                                                       : @"",
                                scoreValue(d.low), scoreValue(d.high), scoreValue(d.omitLow),
                                scoreValue(d.omitHigh), scoreValue(d.noDips), scoreValue(d.noCache),
                                d.resets, roundingStatus(d)];
                [s appendFormat:@"%@,%@,%lld,%d\n", scoreValue(d.tokensPerPercent),
                                d.measured.hours ? scoreValue(d.measured.points) : @"", d.measured.tokens,
                                d.measured.hours];
            }
        }
    }
    return s;
}
