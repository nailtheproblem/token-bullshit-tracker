#import "../src/CodexResets.h"
#import "../src/Curve.h"
#import "../src/Usage.h"
#include <assert.h>

// Synthetic hours, including quota-only observations and model-filtered intervals.
static Hour usage(Count hour) {
    return (Hour){.hour = hour, .total = 3000, .first = 1, .last = 2};
}
static void compactHours(void) {
    Hour rows[] = {usage(100), {.hour = 101, .first = 3, .last = 4}, usage(106), usage(107), usage(108),
                   usage(109)};
    rows[2].last = rows[2].first;
    rows[5].flags = Single;
    NSData *data = [NSData dataWithBytes:rows length:sizeof rows];
    ActivePage p = activePage(data, data, 0, NO);
    assert(p.count == 5 && p.pages == 1);
    assert(p.rows[0].hour == 100 && p.rows[1].hour == 106 && p.rows[4].hour == 109);
    assert(!isfinite(perPoint(p.rows[1])) && !isfinite(p.rolling[2]));
    assert(p.rolling[3] == 4500);
    p = activePage(data, data, 0, YES);
    assert(p.count == 3 && p.rows[1].hour == 107 && p.rows[2].hour == 108);
    assert(p.rolling[2] == 4500);
    assert(activePage(nil, nil, 2, YES).count == 0);
}
static void skippedResets(void) {
    Hour model[] = {usage(31), usage(42), usage(44), usage(45)};
    model[2].flags = Reset;
    Hour account[] = {{.hour = 32, .boundary = 32 * 3600},
                      {.hour = 38, .boundary = 35 * 3600, .estimated = YES},
                      {.hour = 44, .boundary = 44 * 3600 + 1799}};
    NSData *data = [NSData dataWithBytes:model length:sizeof model];
    NSData *all = [NSData dataWithBytes:account length:sizeof account];
    ActivePage p = activePage(data, all, 0, NO);
    assert(!p.markers[0].at && p.resetCounts[1] == 2);
    assert(p.markers[1].at == 35 * 3600 && p.markers[1].estimated);
    assert(p.markers[2].at == 44 * 3600 + 1799 && p.resetCounts[3] == 0);
    p = activePage(data, all, 0, YES);
    assert(p.count == 3 && p.rows[2].hour == 45 && p.markers[2].at == 44 * 3600 + 1799);
}
static void pages(void) {
    Hour rows[26];
    for (int i = 0; i < 26; i++)
        rows[i] = usage(100 + 2 * i);
    rows[2].boundary = 103 * 3600;
    NSData *data = [NSData dataWithBytes:rows length:sizeof rows];
    ActivePage p = activePage(data, data, 0, NO);
    assert(p.pages == 2 && p.count == 24 && p.rows[0].hour == 104 && p.rows[23].hour == 150);
    assert(p.markers[0].at == 103 * 3600);
    p = activePage(data, data, 20, NO);
    assert(p.page == 1 && p.count == 2 && p.rows[1].hour == 102 && !p.markers[1].at);
}
static void curveTests(void) {
    Hour hours[] = {
        {.hour = 10, .total = 500000, .first = 49, .last = 50},
        {.hour = 11, .total = 500000, .first = 50, .last = 50},
        {.hour = 12, .total = 500000, .first = 50, .last = 51},
        {.hour = 13, .total = 150000, .first = 59, .last = 61},
        {.hour = 14, .total = 500000, .first = 61, .last = 62, .flags = Gap},
        {.hour = 15, .total = 500000, .first = 62, .last = 62, .flags = Single},
        {.hour = 16, .total = 500000, .first = 62, .last = 0, .boundary = 16 * 3600 + 10, .flags = Reset},
        {.hour = 17, .total = 500000, .first = 49, .last = 51},
        {.hour = 18, .total = 500000, .first = 51, .last = 55}};
    NSData *data = [NSData dataWithBytes:hours length:sizeof hours];
    NSData *curves = quotaCurves(data, 18 * 3600 + 300);
    assert(curves.length == 2 * sizeof(Curve));
    const Curve *c = curves.bytes;
    assert(!c[0].current && c[0].end == c[1].begin && c[1].current);
    assert(c[0].hours == 6 && c[0].skipped == 2 && c[0].splitBands == 1);
    assert(c[0].halves[0].hours == 1 && c[0].halves[1].hours == 3);
    assert(c[0].bands[4].points == 1 && c[0].bands[5].points == 1);
    assert(drain(c[0].bands[4]) == 2 && drain(c[0].bands[5]) == 1);
    assert(efficiency(c[0].bands[5]) == 1000000 && !isfinite(efficiency(c[0].bands[6])));
    assert(c[1].hours == 1 && c[1].crossed == 1 && c[1].splitBands == 1);
    assert(!isfinite(relativeDrain(c[1])));
    Curve half = {.halves = {{.points = 1, .total = 500000}, {.points = 1, .total = 1000000}}};
    assert(relativeDrain(half) == -50);
    // Late discovery of a scheduled reset must split the correct clock hour.
    Hour delayed[] = {usage(23),
                      {.hour = 24, .total = 100, .first = -1, .last = -1},
                      {.hour = 25, .total = 100, .first = -1, .last = -1},
                      {.hour = 26, .total = 100, .first = 0, .last = 1, .boundary = 24 * 3600 + 95}};
    data = [NSData dataWithBytes:delayed length:sizeof delayed];
    curves = quotaCurves(data, 27 * 3600);
    c = curves.bytes;
    assert(curves.length == 2 * sizeof(Curve) && c[0].hours == 1 && c[1].hours == 2 && c[1].skipped == 1);
}
static void announcementTests(void) {
    NSMutableDictionary *post = [@{
        @"announced_at" : @"2026-01-01T03:20:00Z",
        @"reset_type" : @"regular",
        @"id" : @"123",
        @"source" : @{
            @"type" : @"x_post",
            @"author" : @"thsottiaux",
            @"url" : @"https://x.com/thsottiaux/status/123"
        }
    } mutableCopy];
    NSDictionary *feed = @{@"data" : @[ NSNull.null, post ]};
    NSArray *validPosts = resetAnnouncements(feed);
    assert(validPosts.count == 1 && [validPosts.firstObject[@"id"] isEqual:@123]);
    post[@"reset_type"] = @"banked";
    assert(!resetAnnouncements(feed).count);
    post[@"reset_type"] = @"regular";
    post[@"id"] = @"456";
    assert(!resetAnnouncements(feed).count);
    post[@"id"] = @"123";
    post[@"announced_at"] = NSNull.null;
    assert(!resetAnnouncements(feed).count);
}

int main(void) {
    @autoreleasepool {
        compactHours();
        skippedResets();
        pages();
        curveTests();
        announcementTests();
        puts("Active-hour charts verified");
    }
}
