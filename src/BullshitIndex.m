#import "BullshitIndex.h"
#import "CodexSpeed.h"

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
@property double base, premium, baseNoCache, premiumNoCache;
@property (readonly) Hour row;
@property NSString *model, *group;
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
        @"Incomplete source data", @"Expected usage below 1 pp", @"Unknown speed or mixed plans"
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

// Only tokens between the paired quota readings have a comparable speed.
// Keep the wording and denominator identical in the macOS app and terminal.
NSString *speedSummary(ScorePeriod *d) {
    if (!d.measured.tokens || d.status == SourceFailure)
        return @"";
    NSMutableArray *parts = [NSMutableArray array];
    Count counts[] = {d.fast, d.ultra, d.speedUnknown};
    NSArray *names = @[ @"Fast", @"Ultrafast", @"Unknown" ];
    for (int i = 0; i < 3; i++) {
        if (!counts[i])
            continue;
        double share = 100. * counts[i] / d.measured.tokens;
        NSString *amount = share < .1 ? @"<0.1%"
                           : share > 99.95 && counts[i] < d.measured.tokens
                               ? @">99.9%"
                               : [NSString stringWithFormat:@"%.1f%%", share];
        [parts addObject:[NSString stringWithFormat:@"%@ %@", names[i], amount]];
    }
    return [parts componentsJoinedByString:@" / "];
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

// Within a model the published relative weights are input : cache : output
// = w : 1 : 5w. Use them only to estimate the speed premium on a mixed
// workload. They do not define the size of a quota or replace its readings.
static double baseWork(SpeedTokens t, double w) {
    return w * ((t.total - t.cached) + 4. * t.output);
}
static void speedWork(ScoreRecord *r, Hour h) {
    SpeedMix mix = h.speed;
    if (!mix.plan || mix.unknown || mix.plan == PlanMixed || !matched(h))
        return;
    double w = inputWeight(r.model);
    SpeedTokens all = {matched(h), h.cached - h.unpairedCached, h.output - h.unpairedOutput};
    r.baseNoCache = baseWork(all, w);
    r.base = r.baseNoCache + all.cached;
    SpeedTokens buckets[] = {mix.fast, mix.ultra};
    for (int i = 0; i < 2; i++) {
        SpeedTokens t = buckets[i];
        if (!t.total)
            continue;
        double factor = speedMultiplier(r.model.UTF8String, mix.plan, h.hour, i ? TierUltra : TierFast);
        if (factor <= 1)
            continue;
        double base = baseWork(t, w);
        r.premiumNoCache += (factor - 1) * base;
        r.premium += (factor - 1) * (base + t.cached);
    }
}
static double volume(ScorePool p, BOOL noCache) {
    Count tokens = p.tokens - (noCache ? p.cached : 0);
    double base = noCache ? p.baseNoCache : p.base;
    double premium = noCache ? p.premiumNoCache : p.premium;
    return base > 0 ? tokens * (1. + premium / base) : tokens;
}

@implementation ScoreMatch
- (double)speedAdjustment {
    if (!_supported || !_target.tokens || !_reference.tokens)
        return NAN;
    return (volume(_target, NO) / _target.tokens) / (volume(_reference, NO) / _reference.tokens);
}
@end

static void addHour(ScorePool *p, ScoreRecord *record, BOOL newDay) {
    Hour r = record.row;
    p->tokens += matched(r);
    p->cached += r.cached - r.unpairedCached;
    p->output += r.output - r.unpairedOutput;
    p->accelerated += r.speed.fast.total + r.speed.ultra.total;
    p->requested += r.speed.requested;
    p->base += record.base;
    p->premium += record.premium;
    p->baseNoCache += record.baseNoCache;
    p->premiumNoCache += record.premiumNoCache;
    p->points += quotaChange(r);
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
        addHour(&p, record, lastDay != day);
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

static BOOL aligned(ScoreRecord *record) {
    Hour h = record.row;
    return record.model.length && ![record.model isEqual:@"Unknown"] && matched(h) > 0 && h.startMS > 0 &&
           h.endMS > h.startMS;
}
static BOOL eligible(ScoreRecord *record) {
    Hour h = record.row;
    // Account percentage changes cannot be split between known and unknown
    // work. Omit the whole hour from both sides, retaining all raw readings.
    return aligned(record) && !h.speed.unknown && h.speed.plan != PlanMixed;
}
static BOOL supported(ScorePool ref) {
    return ref.days >= MinimumPeerDays && ref.hours >= MinimumPeerHours &&
           ref.points + 1e-9 >= MinimumPeerPoints;
}
static double expectation(ScorePool target, ScorePool ref) {
    return ref.tokens ? volume(target, NO) / volume(ref, NO) * ref.points : NAN;
}

// Keep account quota out of mixed-model hours. A model may only claim an
// account observation when it owns all of that hour's token activity.
static NSArray<ScoreRecord *> *recordsFor(Reports *reports, NSString *filter, Count now,
                                          NSData *markers) {
    // A scheduled reset can first be observed in a later (even still open)
    // hour, or under another model. Exclude the split hour from both pools
    // and the exported evidence without changing the shared input rows.
    NSIndexSet *split = splitResetHours(markers);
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
    for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++) {
        Hour h = rows[i];
        if (h.hour >= now / 3600 || h.total <= 0)
            continue;
        ScoreRecord *r = [ScoreRecord new];
        r.model = filter.length ? filter : (owners[@(h.hour)] ?: @"");
        r.data = data;
        r.index = i;
        r.interruptedByReset = [split containsIndex:h.hour];
        r.group = [NSString stringWithFormat:@"%d/%@", h.speed.plan, r.model];
        if (eligible(r))
            speedWork(r, h);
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
            measured.points += quotaChange(h);
            d.fast += h.speed.fast.total;
            d.ultra += h.speed.ultra.total;
            d.speedUnknown += h.speed.unknown;
            d.speedRequested += h.speed.requested;
        }
        if (!eligible(r)) {
            d.speedSkipped += aligned(r);
            continue;
        }
        if (!work[r.group])
            work[r.group] = [NSMutableArray array];
        [work[r.group] addObject:r];
    }
    d.measured = measured;
    NSMutableArray *matches = [NSMutableArray array];
    double actualLow = 0, actualHigh = 0, expectedLow = 0, expectedHigh = 0;
    double cleanActual = 0, cleanExpected = 0, uncachedExpected = 0;
    double leaveOut[ReferenceDays] = {0};
    unsigned used = 0;
    for (NSString *group in [work.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        ScoreMatch *m = [ScoreMatch new];
        ScoreRecord *firstRecord = work[group].firstObject;
        m.model = firstRecord.model;
        m.plan = firstRecord.row.speed.plan;
        ScorePool target = collect(work[group], NO);
        m.target = target;
        ScorePool byDay[ReferenceDays] = {0};
        NSMutableArray *peers = [NSMutableArray array];
        for (NSUInteger i = reference.location; i < NSMaxRange(reference); i++) {
            ScoreRecord *r = records[i];
            if (![r.group isEqual:group] || !eligible(r) || !similar(target, r.row))
                continue;
            [peers addObject:r];
            int lag = (int)((start - midnight(r.row.hour)) / 24) - 1;
            addHour(&byDay[lag], r, NO);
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
        d.acceleratedTarget += target.accelerated;
        d.acceleratedReference += ref.accelerated;
        d.requestedTarget += target.requested;
        d.requestedReference += ref.requested;
        m.expected = expectation(target, ref);
        d.expected += m.expected;
        d.actual += target.points;
        double scale = volume(target, NO) / volume(ref, NO);
        actualLow += fmax(0, target.points - target.runs);
        actualHigh += target.points + target.runs;
        expectedLow += scale * fmax(0, ref.points - ref.runs);
        expectedHigh += scale * (ref.points + ref.runs);
        // Sensitivities hold the set of comparable models and peer assignments fixed.
        ScorePool ct = collect(work[group], YES), cr = collect(peers, YES);
        cleanActual += ct.points;
        cleanExpected += ct.tokens && cr.points > 0 ? expectation(ct, cr) : NAN;
        uncachedExpected += ref.tokens > ref.cached && target.tokens > target.cached
                                ? volume(target, YES) / volume(ref, YES) * ref.points
                                : NAN;
        for (int j = 0; j < ReferenceDays; j++) {
            if (byDay[j].hours)
                used |= 1u << j;
            ScorePool rest = ref;
            rest.tokens -= byDay[j].tokens;
            rest.base -= byDay[j].base;
            rest.premium -= byDay[j].premium;
            rest.points = fmax(0, ref.points - byDay[j].points);
            leaveOut[j] += expectation(target, rest);
        }
    }
    d.matches = matches;
    d.referenceDays = __builtin_popcount(used);
    d.coverage = d.raw ? 100. * d.tokens / d.raw : 0;
    double minimum = hourly ? MinimumHourlyExposure : MinimumExposure;
    d.status = history.failed                            ? SourceFailure
               : !matches.count && d.speedSkipped        ? MissingSpeed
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
static NSString *quotaValue(double d) {
    // Preserve the existing CSV representation whenever it round-trips.
    // Tiny increases must not disappear next to a finite per-point rate.
    NSString *standard = scoreValue(d);
    if (!standard.length || standard.doubleValue == d)
        return standard;
    return [NSString stringWithFormat:@"%.17g", d];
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
                 "first_pp,last_pp,start_ms,end_ms,flags_mask,prior_peak_pp,quota_plan,"
                 "fast_tokens,fast_cached,fast_output,ultrafast_tokens,ultrafast_cached,"
                 "ultrafast_output,unknown_speed_tokens,requested_speed_tokens\n"];
        for (ScoreRecord *r in history.records) {
            @autoreleasepool {
                Hour h = r.row;
                Count tokens = matched(h);
                [s appendFormat:@"%@,%@,%lld,%@,%lld,%lld,%lld,%lld,%lld,%.17g,%.17g,%lld,%lld,%d,%.17g,",
                                prefix, stamp(h.hour * 3600, @"yyyy-MM-dd"), h.hour, csvQuoted(r.model),
                                h.total, h.unpaired, tokens, tokens ? h.cached - h.unpairedCached : 0,
                                tokens ? h.output - h.unpairedOutput : 0, h.first, h.last, h.startMS,
                                h.endMS, h.flags, h.priorPeak];
                SpeedMix m = tokens ? h.speed : (SpeedMix){0};
                [s appendFormat:@"%@,%lld,%lld,%lld,%lld,%lld,%lld,%lld,%lld\n",
                                tokens && history.provider == Codex ? planLabel(m.plan) : @"", m.fast.total,
                                m.fast.cached, m.fast.output, m.ultra.total, m.ultra.cached, m.ultra.output,
                                m.unknown, m.requested];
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
                     "tokens_per_1pct,measured_pp,measured_tokens,measured_hours,fast_tokens,"
                     "ultrafast_tokens,unknown_speed_tokens,requested_speed_tokens,speed_excluded_hours,"
                     "accelerated_scored_tokens,accelerated_reference_tokens,requested_reference_tokens\n"];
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
                                d.tokens ? quotaValue(d.actual) : @"",
                                d.tokens ? quotaValue(d.expected) : @"",
                                d.status == ScoreReady ? scoreValue(100 * (d.actual / d.expected - 1))
                                                       : @"",
                                scoreValue(d.low), scoreValue(d.high), scoreValue(d.omitLow),
                                scoreValue(d.omitHigh), scoreValue(d.noDips), scoreValue(d.noCache),
                                d.resets, roundingStatus(d)];
                [s appendFormat:@"%@,%@,%lld,%d,", scoreValue(d.tokensPerPercent),
                                d.measured.hours ? quotaValue(d.measured.points) : @"", d.measured.tokens,
                                d.measured.hours];
                [s appendFormat:@"%lld,%lld,%lld,%lld,%d,%lld,%lld,%lld\n", d.fast, d.ultra, d.speedUnknown,
                                d.speedRequested, d.speedSkipped, d.acceleratedTarget,
                                d.acceleratedReference, d.requestedReference];
            }
        }
    }
    return s;
}
