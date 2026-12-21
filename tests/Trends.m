#import "../src/Trends.h"
#import "../src/LogReader.h"
#include <assert.h>
#include <time.h>

static Count kst(const char *date) {
    struct tm t = {0};
    assert(strptime(date, "%Y-%m-%d %H", &t));
    return timegm(&t) / 3600 - 9;
}
static void calendar(void) {
    Count end = kst("2024-03-01 00");
    TrendPeriod p = trendPeriod(end * 3600 + 1, YES, 1);
    assert(p.start == kst("2024-02-01 00") && p.end == end && p.stop == end);
    assert(p.end - p.start == 29 * 24);
    p = trendPeriod(kst("2025-03-31 07") * 3600, YES, 1);
    assert(p.end - p.start == 28 * 24);
    Count monday = kst("2025-12-29 00");
    p = trendPeriod(monday * 3600 + 60, NO, 0);
    assert(p.start == monday && p.stop == monday && p.end == monday + 168);
    assert(periodOffset(monday * 3600, NO, monday - 1) == 1);
    assert(periodOffset(monday * 3600, NO, monday - 168) == 1);
    assert(periodOffset(monday * 3600, NO, monday - 169) == 2);
    assert(periodOffset(monday * 3600, YES, kst("2026-01-01 00")) == -1);
    for (int mode = 0; mode < 2; mode++) {
        Count now = kst("2026-01-02 12") * 3600;
        for (int offset = 0; offset < 120; offset++) {
            p = trendPeriod(now, mode, offset);
            TrendPeriod prior = trendPeriod(now, mode, offset + 1);
            assert(p.start == prior.end && p.start == prior.stop);
            assert(periodOffset(now, mode, p.start) == offset);
            assert(periodOffset(now, mode, p.end - 1) == offset);
            assert((p.start + 9) % 24 == 0);
        }
    }
}
static HistorySeries *group(Provider source, NSString *model, HistoryRow *rows, size_t bytes) {
    HistorySeries *s = [HistorySeries new];
    s.source = source;
    s.model = model;
    s.rows = [NSMutableData dataWithBytes:rows length:bytes];
    return s;
}
static void trendMath(void) {
    Count now = kst("2024-03-03 03") * 3600 + 1800;
    HistoryRow rows[] = {
        {kst("2024-02-01 00"), {100, 300, 20, 2}}, {kst("2024-02-03 02"), {50, 15, 15, 1}},
        {kst("2024-02-03 03"), {4000, 0, 0, 1}},   {kst("2024-03-01 00"), {200, 100, 100, 2}},
        {kst("2024-03-03 02"), {30, 20, 50, 1}},   {kst("2024-03-03 03"), {5000, 0, 0, 1}}};
    HistoryRow other[] = {{kst("2024-03-01 00"), {20, 20, 10, 1}}};
    History *h = [History new];
    h.series = @[ group(Codex, @"A", rows, sizeof rows), group(Claude, @"A", other, sizeof other) ];
    h.firstHour = rows[0].hour;
    TrendReport *r = trendReport(h, now, YES, 0, AllSources, @"", TotalVolume);
    assert(r.models.count == 2 && r.current.stop - r.current.start == 51);
    assert(r.previous.stop - r.previous.start == 51 && comparable(r));
    assert(volumeFor(r.overall.current, TotalVolume) == 550);
    assert(volumeFor(r.overall.previous, TotalVolume) == 500);
    assert(volumeFor(r.overall.current, LessCache) == 410);
    assert(volumeFor(r->sources[Codex].current, OutputVolume) == 150);
    assert(volumeFor(r->days[0].current, CacheVolume) == 120);
    assert(volumeFor(r->hours[50].current, TotalVolume) == 100);
    assert(!r->hours[51].current.events && !r->hours[51].previous.events);
    assert(volumeFor(r->heat[4][0], TotalVolume) == 450);
    assert(volumeFor(r->heat[6][2], TotalVolume) == 100);
    assert(volumeFor(r->columns[11].volume, TotalVolume) == 550);
    assert(volumeFor(r->columns[10].volume, TotalVolume) == 4500);
    assert(volumeChange(r.overall, TotalVolume) == 10);
    assert(isnan(volumeChange(r->sources[Claude], TotalVolume)));
    assert(dailyPace(r.overall.current, TotalVolume, r.current) == 550 * 24. / 51);
    assert(isnan(volumeChange((TrendPair){{0, 40, 0, 2}, {40, 0, 0, 1}}, CacheVolume)));
    assert(volumeChange((TrendPair){{0, 40, 0, 2}, {40, 0, 0, 1}}, InputVolume) == -100);
    r = trendReport(h, now, YES, 0, Codex, @"A", InputVolume);
    assert(r.models.count == 1 && r.overall.current.input == 230);
    assert(volumeChange(r.overall, TotalVolume) == 0);
    r = trendReport(h, kst("2024-03-30 00") * 3600, YES, 0, AllSources, @"", TotalVolume);
    assert(comparable(r) && r.previous.stop == r.previous.end);
    r = trendReport(h, kst("2024-03-30 01") * 3600, YES, 0, AllSources, @"", TotalVolume);
    assert(!comparable(r));
    r = trendReport(h, kst("2024-04-01 00") * 3600, YES, 1, AllSources, @"", TotalVolume);
    assert(comparable(r) && r.current.end - r.current.start == 744);
    assert(r.previous.end - r.previous.start == 696);
    h.errors = 1;
    h.failedSources = 1u << Claude;
    assert(!comparable(trendReport(h, now, YES, 0, AllSources, @"", TotalVolume)));
    assert(comparable(trendReport(h, now, YES, 0, Codex, @"", TotalVolume)));
    assert(!comparable(trendReport(h, now, YES, 0, Claude, @"", TotalVolume)));
}
static void cacheRename(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (int i = 0; i < 6; i++) {
        NSString *base = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSString *earlier = [base stringByAppendingPathComponent:@"io.github.token-usage-shitting-detector/v3"];
        NSString *old = i < 3 ? earlier : [base stringByAppendingPathComponent:@"io.github.token-bullshit-detector/v3"];
        NSString *dest = [base stringByAppendingPathComponent:@"io.github.token-bullshit-tracker/v3"];
        NSString *name = @"codex-reset-labels.json";
        NSString *prior = [old stringByAppendingPathComponent:name];
        NSString *current = [dest stringByAppendingPathComponent:name];
        assert([fm createDirectoryAtPath:old withIntermediateDirectories:YES attributes:nil error:nil]);
        assert([@"preserved" writeToFile:prior atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        if (i >= 3)
            assert([fm createDirectoryAtPath:earlier withIntermediateDirectories:YES attributes:nil error:nil]);
        if (i % 3 != 0) {
            NSString *dir = i % 3 == 1 ? dest.stringByDeletingLastPathComponent : dest;
            assert([fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil]);
        }
        if (i % 3 == 2)
            assert([@"new" writeToFile:current atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        for (int attempt = 0; attempt < 2; ++attempt) {
            assert([defaultCachePath(base) isEqual:dest]);
            NSString *value = [NSString stringWithContentsOfFile:current
                                                        encoding:NSUTF8StringEncoding
                                                           error:nil];
            assert([value isEqual:i % 3 == 2 ? @"new" : @"preserved"]);
            assert([fm fileExistsAtPath:old] == (i % 3 == 2));
            if (i >= 3)
                assert([fm fileExistsAtPath:earlier]);
        }
        assert([fm removeItemAtPath:base error:nil]);
    }
}

int main(void) {
    @autoreleasepool {
        cacheRename();
        calendar();
        trendMath();
        puts("KST periods, equal exposure, activity and model trends verified");
    }
}
