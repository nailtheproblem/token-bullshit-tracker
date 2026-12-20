#import "Usage.h"
NSData *boundaries(NSData *rows) {
    NSMutableData *result = [NSMutableData data];
    const Hour *a = rows.bytes;
    for (NSUInteger i = 0; i < rows.length / sizeof(Hour); i++) {
        if (!a[i].boundary)
            continue;
        Boundary b = {.at = a[i].boundary, .estimated = a[i].estimated};
        [result appendBytes:&b length:sizeof b];
    }
    return result;
}
// Compare full clock hours only. Skip the hour containing a mid-hour reset.
// Do not cross a second recorded boundary or use a still-open hour.
Comparison compareReset(NSData *data, Boundary b, int hours, Count now) {
    Count left = b.at / 3600, right = (b.at + 3599) / 3600;
    Count span = MIN((Count)hours, now / 3600 - right);
    if (!data.length)
        return (Comparison){0};
    const Hour *a = data.bytes;
    for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++) {
        Count other = a[i].boundary;
        if (!other || other == b.at)
            continue;
        span = MIN(span, other < b.at ? left - (other + 3599) / 3600 : other / 3600 - right);
    }
    if (span <= 0 || !b.at)
        return (Comparison){0};
    Comparison result = {.hours = (int)span,
                         .before = poolHours(data, left - span, left),
                         .after = poolHours(data, right, right + span)};
    for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++) {
        Hour r = a[i];
        if (r.hour >= left - span && r.hour < left)
            result.allBefore += r.total;
        if (r.hour >= right && r.hour < right + span)
            result.allAfter += r.total;
    }
    return result;
}
NSString *resetCSV(NSData *data, Count now) {
    NSMutableString *s = [@"reset_kst,timing,side,hours,total_tokens,eligible_hours,eligible_tokens,change_"
                          @"pp,pp_per_million,tokens_per_pp\n" mutableCopy];
    NSData *points = boundaries(data);
    const Boundary *a = points.bytes;
    for (NSUInteger i = 0; i < points.length / sizeof(Boundary); i++) {
        int previous = 0;
        for (NSNumber *duration in @[ @1, @3, @6, @12, @24, @48 ]) {
            Comparison c = compareReset(data, a[i], duration.intValue, now);
            if (!c.hours || previous == c.hours)
                continue;
            previous = c.hours;
            for (int side = 0; side < 2; side++) {
                Pool p = side ? c.after : c.before;
                [s appendFormat:@"%@,%@,%@,%d,%lld,%d,%lld,", stamp(a[i].at, @"yyyy-MM-dd HH:mm:ss"),
                                a[i].estimated ? @"observed" : @"scheduled", side ? @"after" : @"before",
                                c.hours, side ? c.allAfter : c.allBefore, p.hours, p.tokens];
                if (p.tokens)
                    [s appendFormat:@"%g,%.6f,", p.points, p.points * 1e6 / p.tokens];
                else
                    [s appendString:@",,"];
                if (p.points > 0)
                    [s appendFormat:@"%lld", llround(pooledRate(p))];
                [s appendString:@"\n"];
            }
        }
    }
    return s;
}
