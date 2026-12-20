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
int main(void) {
    @autoreleasepool {
        compactHours();
        skippedResets();
        pages();
        puts("Active-hour charts verified");
    }
}
