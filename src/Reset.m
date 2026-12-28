#import "CodexResets.h"
// A delayed scheduled deadline belongs before the reset observed in the
// reporting hour. Only the latter may have a user label or an announcement.
static int rowBoundaries(const Hour *r, Boundary out[2]) {
    int n = 0;
    if (r->deferredReset)
        out[n++] = (Boundary){.at = r->deferredReset, .origin = OriginScheduled};
    if (r->boundary)
        out[n++] = (Boundary){.at = r->boundary,
                              .estimated = r->estimated,
                              .origin = r->estimated ? r->origin : OriginScheduled,
                              .noManual = r->noManual,
                              .staged = r->staged,
                              .postTime = r->postTime,
                              .postID = r->postID};
    return n;
}
NSData *boundaries(NSData *rows) {
    NSMutableData *result = [NSMutableData data];
    const Hour *a = rows.bytes;
    for (NSUInteger i = 0; i < rows.length / sizeof(Hour); i++) {
        Boundary points[2];
        int n = rowBoundaries(&a[i], points);
        if (n)
            [result appendBytes:points length:n * sizeof(Boundary)];
    }
    return result;
}
NSIndexSet *splitResetHours(NSData *markers) {
    const Boundary *points = markers.bytes;
    NSMutableIndexSet *split = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < markers.length / sizeof(Boundary); i++) {
        Count at = points[i].at;
        if (at > 0 && at % 3600)
            [split addIndex:at / 3600];
    }
    return split;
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
        Boundary points[2];
        int n = rowBoundaries(&a[i], points);
        for (int j = 0; j < n; j++) {
            Count other = points[j].at;
            if (other != b.at)
                span = MIN(span, other < b.at ? left - (other + 3599) / 3600 : other / 3600 - right);
        }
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
                          @"pp,pp_per_million,tokens_per_pp,reset_source,no_manual_use,announcement_kst,"
                          @"source_url,runs,scenario_low_pct,scenario_high_pct\n" mutableCopy];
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
                    [s appendFormat:@"%.17g,%.6f,", p.points, p.points * 1e6 / p.tokens];
                else
                    [s appendString:@",,"];
                if (isfinite(pooledRate(p)))
                    [s appendFormat:@"%.0f", round(pooledRate(p))];
                [s appendFormat:@",%@,%@,%@,%@", originCode(a[i].origin), a[i].noManual ? @"yes" : @"",
                                a[i].postTime ? stamp(a[i].postTime, @"yyyy-MM-dd HH:mm:ss") : @"",
                                a[i].postID
                                    ? [NSString stringWithFormat:@"https://x.com/thsottiaux/status/%lld",
                                                                 a[i].postID]
                                    : @""];
                Range bounds = roundingScenario(c.before, c.after);
                [s appendFormat:@",%d,", p.runs];
                if (side && isfinite(bounds.low))
                    [s appendFormat:@"%.8f", bounds.low];
                [s appendString:@","];
                if (side && isfinite(bounds.high))
                    [s appendFormat:@"%.8f", bounds.high];
                else if (side && isinf(bounds.high))
                    [s appendString:@"unbounded"];
                [s appendString:@"\n"];
            }
        }
    }
    return s;
}

static BOOL displayed(Hour row, BOOL ratesOnly) {
    return row.total > 0 && (!ratesOnly || isfinite(perPoint(row)));
}
ActivePage activePage(NSData *data, NSData *account, int page, BOOL ratesOnly) {
    const Hour *rows = data.bytes;
    NSUInteger length = data.length / sizeof(Hour);
    int count = 0;
    for (NSUInteger i = 0; i < length; i++)
        if (displayed(rows[i], ratesOnly))
            count++;
    ActivePage pageData = {.pages = (count + 23) / 24};
    if (!count)
        return pageData;
    pageData.page = MAX(0, MIN(page, pageData.pages - 1));
    int end = count - pageData.page * 24, start = MAX(0, end - 24);
    Count previousEnd = 0;
    int index = 0;
    for (NSUInteger i = 0; i < length && index < end; i++) {
        if (!displayed(rows[i], ratesOnly))
            continue;
        if (index++ < start) {
            previousEnd = (rows[i].hour + 1) * 3600;
            continue;
        }
        int col = pageData.count++;
        pageData.rows[col] = rows[i];
        // Preserve real three-clock-hour windows even when the chart hides inactive hours.
        pageData.rolling[col] = rollingRate(rows, i);
    }
    // The underlying account can record a reset during an idle interval or another model's run.
    // Mark the first active hour at or after the reset, including at a page boundary.
    if (!previousEnd)
        previousEnd = pageData.rows[0].hour * 3600;
    const Hour *aggregate = account.bytes;
    for (NSUInteger i = 0; i < account.length / sizeof(Hour); i++) {
        Boundary points[2];
        int n = rowBoundaries(&aggregate[i], points);
        for (int j = 0; j < n; j++) {
            Count t = points[j].at;
            if (t < previousEnd)
                continue;
            int col = 0;
            while (col < pageData.count && (pageData.rows[col].hour + 1) * 3600 <= t)
                col++;
            if (col == pageData.count)
                continue;
            pageData.resetCounts[col]++;
            if (t >= pageData.markers[col].at)
                pageData.markers[col] = points[j];
        }
    }
    return pageData;
}
