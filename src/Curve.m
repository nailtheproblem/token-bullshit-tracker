#import "Curve.h"

double drain(Band b) {
    return b.total > 0 ? b.points * 1e6 / b.total : NAN;
}
double efficiency(Band b) {
    return b.points > 0 ? b.total / b.points : NAN;
}
double contrast(Band first, Band second) {
    double a = drain(first), b = drain(second);
    return a > 0 && b > 0 ? (b / a - 1) * 100 : NAN;
}
double relativeDrain(Curve c) {
    return contrast(c.halves[0], c.halves[1]);
}
double uncachedContrast(Curve c) {
    for (int i = 0; i < 2; i++)
        c.halves[i].total -= c.halves[i].cached;
    return relativeDrain(c);
}
static Pool bandPool(Band b) {
    return (Pool){.tokens = b.total, .points = b.points, .runs = b.runs};
}
Range curveScenario(Curve c) {
    return roundingScenario(bandPool(c.halves[0]), bandPool(c.halves[1]));
}
static void record(Band *b, Hour h) {
    if (!h.startMS || b->endMS != h.startMS)
        b->runs++;
    b->endMS = h.endMS;
    if (h.flags & Reversal)
        b->dips++;
    b->total += matched(h);
    b->cached += h.cached - h.unpairedCached;
    b->output += h.output - h.unpairedOutput;
    b->points += h.last - h.first;
    b->hours++;
}
// Assign each whole hour independently at each resolution. Never interpolate across a threshold.
// A rise ending exactly on a threshold belongs to the lower band. A flat hour at 50 starts the upper band.
static int bucket(Hour h, int step) {
    int lo = MIN(100 / step - 1, (int)floor(h.first / step));
    int hi = h.last > h.first ? (int)ceil(h.last / step) - 1 : lo;
    return lo == hi ? lo : -1;
}
NSData *quotaCurves(NSData *data, Count now) {
    NSMutableData *result = [NSMutableData data];
    const Hour *rows = data.bytes;
    int n = (int)(data.length / sizeof(Hour));
    // A scheduled deadline can be recorded several hours after it actually passed.
    NSData *events = boundaries(data);
    const Boundary *resets = events.bytes;
    NSUInteger next = 0, count = events.length / sizeof(Boundary);
    Curve c = {0};
    for (int i = 0; i < n; i++) {
        Hour h = rows[i];
        Count start = h.hour * 3600;
        while (next < count && resets[next].at < start + 3600) {
            Count at = resets[next++].at;
            if (c.hours) {
                c.end = at;
                [result appendBytes:&c length:sizeof c];
            }
            c = (Curve){.begin = at};
        }
        if (!h.total || h.hour >= now / 3600)
            continue;
        if ((h.flags & Reset) || c.begin > start)
            continue;
        if (!c.hours) {
            c.firstIndex = i;
            if (!c.begin)
                c.begin = h.hour * 3600;
        }
        c.lastIndex = i;
        c.end = (h.hour + 1) * 3600;
        c.total += h.total;
        c.hours++;
        if (!matched(h)) {
            c.skipped++;
            continue;
        }
        int half = bucket(h, 50), tenth = bucket(h, 10);
        if (half >= 0) {
            record(&c.halves[half], h);
            if (!(h.flags & Reversal))
                record(&c.noDips[half], h);
            if (!(h.flags & Partial))
                record(&c.noPartial[half], h);
        } else
            c.crossed++;
        if (tenth >= 0)
            record(&c.bands[tenth], h);
        else
            c.splitBands++;
    }
    if (c.hours) {
        c.current = YES;
        [result appendBytes:&c length:sizeof c];
    }
    return result;
}
NSString *curveCSV(NSData *curves) {
    NSMutableString *s =
        [@"from_kst,until_kst,cycle,range_used_pct,hours,total_tokens,cached_tokens,output_tokens,change_"
         @"pp,tokens_per_pp,pp_per_million,excluded_crossings,missing_hours,runs,dip_hours,cycle_start_s,"
         @"cycle_end_s,local_tokens,relative_drain_pct,scenario_low_pct,scenario_high_pct,no_dips_pct,no_"
         @"partial_pct,without_cache_reads_pct\n" mutableCopy];
    const Curve *cs = curves.bytes;
    for (NSUInteger i = 0; i < curves.length / sizeof(Curve); i++) {
        Curve c = cs[i];
        for (int j = 0; j < 12; j++) {
            Band b = j < 2 ? c.halves[j] : c.bands[j - 2];
            int start = j < 2 ? 50 * j : 10 * (j - 2);
            [s appendFormat:@"%@,%@,%@,%d-%d,%d,%lld,%lld,%lld,%.10g,", stamp(c.begin, @"yyyy-MM-dd HH:mm"),
                            stamp(c.end, @"yyyy-MM-dd HH:mm"), c.current ? @"latest" : @"past", start,
                            start + (j < 2 ? 50 : 10), b.hours, b.total, b.cached, b.output, b.points];
            if (isfinite(efficiency(b)))
                [s appendFormat:@"%.0f", efficiency(b)];
            [s appendString:@","];
            if (isfinite(drain(b)))
                [s appendFormat:@"%.6f", drain(b)];
            [s appendFormat:@",%d,%d,%d,%d,%lld,%lld,%lld", j < 2 ? c.crossed : c.splitBands, c.skipped,
                            b.runs, b.dips, c.begin, c.end, c.total];
            Range bounds = curveScenario(c);
            double values[] = {relativeDrain(c),
                               bounds.low,
                               bounds.high,
                               contrast(c.noDips[0], c.noDips[1]),
                               contrast(c.noPartial[0], c.noPartial[1]),
                               uncachedContrast(c)};
            for (int k = 0; k < 6; k++) {
                [s appendString:@","];
                if (j == 1 && isfinite(values[k]))
                    [s appendFormat:@"%.8f", values[k]];
                else if (j == 1 && isinf(values[k]))
                    [s appendString:@"unbounded"];
            }
            [s appendString:@"\n"];
        }
    }
    return s;
}
NSString *stepCSV(NSData *steps) {
    NSMutableString *s = [@"from_kst,until_kst,from_used_pct,to_used_pct,total_tokens\n" mutableCopy];
    const QuotaStep *a = steps.bytes;
    for (NSUInteger i = 0; i < steps.length / sizeof(QuotaStep); i++) {
        QuotaStep row = a[i];
        if (!wholeStep(row))
            continue;
        [s appendFormat:@"%@,%@,%d,%d,%lld\n", stamp(row.from / 1000, @"yyyy-MM-dd HH:mm:ss"),
                        stamp(row.to / 1000, @"yyyy-MM-dd HH:mm:ss"), row.used - 1, row.used, row.total];
    }
    return s;
}

NSString *intervalCSV(NSData *steps, Count now) {
    NSMutableString *out = [@"day_kst,hour_kst,from_kst,until_kst,from_used_pct,to_used_pct,"
                             "change_pp,total_tokens,tokens_per_1pct,initial,averaged,gap_over_30m,"
                             "from_ms,until_ms\n" mutableCopy];
    const QuotaStep *rows = steps.bytes;
    NSRange closed = stepRange(steps, 0, now / 3600);
    for (NSUInteger i = 0; i < closed.length; i++) {
        @autoreleasepool {
            QuotaStep s = rows[i];
            Count end = s.to / 1000;
            [out appendFormat:@"%@,%@,%@,%@,%d,%d,%d,%lld,%.10f,%d,%d,%d,%lld,%lld\n",
                              stamp(end, @"yyyy-MM-dd"), stamp(end, @"HH:00"),
                              stamp(s.from / 1000, @"yyyy-MM-dd HH:mm:ss"),
                              stamp(end, @"yyyy-MM-dd HH:mm:ss"), s.used - s.points, s.used, s.points,
                              s.total, (double)s.total / s.points, s.initial, s.points > 1, s.gap, s.from,
                              s.to];
        }
    }
    return out;
}
