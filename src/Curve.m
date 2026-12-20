#import "Curve.h"

double drain(Band b) {
    return b.total > 0 ? b.points * 1e6 / b.total : NAN;
}
double efficiency(Band b) {
    return b.points > 0 ? b.total / b.points : NAN;
}
double relativeDrain(Curve c) {
    double a = drain(c.halves[0]), b = drain(c.halves[1]);
    return a > 0 && b > 0 ? (b / a - 1) * 100 : NAN;
}
static void record(Band *b, Hour h) {
    b->total += h.total;
    b->cached += h.cached;
    b->output += h.output;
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
        if (!valid(h) || h.last > 100 || !isfinite(h.last) || !isfinite(h.first)) {
            c.skipped++;
            continue;
        }
        int half = bucket(h, 50), tenth = bucket(h, 10);
        if (half >= 0)
            record(&c.halves[half], h);
        else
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
         @"pp,tokens_per_pp,pp_per_million,excluded_crossings,missing_hours\n" mutableCopy];
    const Curve *cs = curves.bytes;
    for (NSUInteger i = 0; i < curves.length / sizeof(Curve); i++) {
        Curve c = cs[i];
        for (int j = 0; j < 12; j++) {
            Band b = j < 2 ? c.halves[j] : c.bands[j - 2];
            int start = j < 2 ? 50 * j : 10 * (j - 2);
            [s appendFormat:@"%@,%@,%@,%d-%d,%d,%lld,%lld,%lld,%g,", stamp(c.begin, @"yyyy-MM-dd HH:mm"),
                            stamp(c.end, @"yyyy-MM-dd HH:mm"), c.current ? @"latest" : @"past", start,
                            start + (j < 2 ? 50 : 10), b.hours, b.total, b.cached, b.output, b.points];
            if (isfinite(efficiency(b)))
                [s appendFormat:@"%.0f", efficiency(b)];
            [s appendString:@","];
            if (isfinite(drain(b)))
                [s appendFormat:@"%.6f", drain(b)];
            [s appendFormat:@",%d,%d\n", j < 2 ? c.crossed : c.splitBands, c.skipped];
        }
    }
    return s;
}
NSString *stepCSV(NSData *steps) {
    NSMutableString *s = [@"from_kst,until_kst,from_used_pct,to_used_pct,total_tokens\n" mutableCopy];
    const QuotaStep *a = steps.bytes;
    for (NSUInteger i = 0; i < steps.length / sizeof(QuotaStep); i++) {
        QuotaStep row = a[i];
        [s appendFormat:@"%@,%@,%d,%d,%lld\n", stamp(row.from / 1000, @"yyyy-MM-dd HH:mm:ss"),
                        stamp(row.to / 1000, @"yyyy-MM-dd HH:mm:ss"), row.used - 1, row.used, row.total];
    }
    return s;
}
