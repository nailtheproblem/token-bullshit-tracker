// Render the actual view with deterministic synthetic rows. No local session access.
#define PREVIEW
#import "../src/App.m"
#import "../src/CodexSpeed.h"

static History *exampleHistory(Count now) {
    History *history = [History new];
    history.files = 186;
    history.firstHour = trendPeriod(now, YES, 12).start;
    history.lastHour = now / 3600 - 1;
    NSArray *names = @[
        @"gpt-5.1-codex", @"claude-sonnet-4-5", @"gemini-3-pro", @"gemini-2.5-flash", @"gpt-5-mini",
        @"claude-opus-4-5"
    ];
    NSMutableArray *series = [NSMutableArray array];
    uint32_t seed = 5413;
    for (int i = 0; i < (int)names.count; i++) {
        HistorySeries *s = [HistorySeries new];
        s.rows = [NSMutableData data];
        s.model = names[i];
        s.source = i % 4;
        for (Count hour = history.firstHour; hour <= history.lastHour; hour++) {
            int h = (int)((hour + 9) % 24);
            Count day = (hour + 9) / 24;
            seed = seed * 1664525u + 1013904223u;
            if (seed % 10 > (h < 7 ? 0 : h < 10 ? 2 : h < 19 ? 7 : 4))
                continue;
            int month = periodOffset(now, YES, hour);
            double level =
                (double[]){1, 1.3, .94, .75, 1.14, .63, 1.03, .7, .86, .45, .53, .64, .41}[month];
            if (month == 1 && (i == 1 || i == 4))
                level *= .51;
            Count unit = (Count)(level * (4 + day * 11 % 19) * (4000 + seed % 9500) / (i + 1));
            HistoryRow row = {hour, {unit * 2, unit * (6 + i), unit / 2, 1 + seed % 6}};
            [s.rows appendBytes:&row length:sizeof row];
        }
        [series addObject:s];
    }
    history.series = series;
    return history;
}

static Reports *exampleScores(Count now) {
    NSMutableData *all = [NSMutableData data], *modelA = [NSMutableData data],
                  *modelB = [NSMutableData data];
    Count yesterday = (now / 3600 + 9) / 24 * 24 - 33;
    int cost[] = {8, 10, 11, 9, 12, 10, 15, 10, 16, 14, 11, 19, 14, 12, 22, 11, 13, 17, 15, 26};
    int used = 0;
    for (int i = 0; i < 20; i++) {
        Count start = yesterday - (19 - i) * 24;
        BOOL reset = used + cost[i] > 100;
        if (reset)
            used = 0;
        for (int j = 0; j < 8; j++) {
            Count hour = start + j + 10;
            Count n = 10000000 + 2000000 * ((i * 5 + j * 7) % 6);
            int points = cost[i] / 8 + (j < cost[i] % 8);
            Hour r = {.hour = hour,
                      .total = n,
                      .cached = n * 91 / 100,
                      .input = n * 8 / 100,
                      .output = n / 100,
                      .first = used,
                      .last = used + points,
                      .startMS = hour * 3600000,
                      .endMS = (hour + 1) * 3600000,
                      .flags = j == 3 && i % 4 == 3 ? Reversal : 0};
            if (j == 0 && reset)
                r.boundary = start * 3600;
            if (i == 19 && j == 6)
                r.flags |= Gap;
            r.speed.plan = PlanPro;
            r.speed.requested = n;
            if (j == 2 || j == 7)
                r.speed.fast = (SpeedTokens){n, r.cached, r.output};
            used += points;
            [all appendBytes:&r length:sizeof r];
            [(j < 4 ? modelA : modelB) appendBytes:&r length:sizeof r];
        }
    }
    return @{@"" : all, @"gpt-6.3-astra" : modelA, @"gpt-6.2-sol" : modelB};
}

static NSData *exampleSteps(NSData *all) {
    NSMutableData *result = [NSMutableData data];
    const Hour *rows = all.bytes;
    for (NSUInteger i = 0; i < all.length / sizeof(Hour); i++) {
        Hour h = rows[i];
        int change = (int)(h.last - h.first);
        Count remaining = h.total, at = h.startMS;
        for (int j = 0; j < change;) {
            int points = j == 0 && change >= 2 && i % 8 == 6 ? 2 : 1;
            Count end = h.startMS + (j + points) * 3540000 / change;
            Count tokens = j + points == change         ? remaining
                           : change == 3 && points == 1 ? (j ? h.total * 5 / 12 : h.total / 4)
                                                        : h.total * points / change;
            QuotaStep s = {.from = at,
                           .to = end,
                           .total = tokens,
                           .used = (int)h.first + j + points,
                           .points = points,
                           .initial = j == 0 && i % 8 == 0,
                           .gap = (h.flags & Gap) && end - at > 1800000};
            [result appendBytes:&s length:sizeof s];
            remaining -= tokens;
            at = end;
            j += points;
        }
    }
    return result;
}

// Exercise both export entry points without opening modal UI or writing files.
@interface PreviewController : Controller
@property NSMenu *options;
@property NSInteger choice;
@end
@implementation PreviewController
- (void)showExportMenu:(NSMenu *)menu {
    self.options = menu;
}
- (void)writeExport:(NSInteger)choice {
    self.choice = choice;
}
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        PreviewController *c = [PreviewController new];
        [c setup];
        if (!c.providers[Codex].image.isValid || ![c.providers[Codex].title isEqual:@"ChatGPT"])
            return 1;
        NSView *root = [c workspace:829];
        NSRect frame = root.frame;
        NSWindow *w = [[NSWindow alloc] initWithContentRect:frame
                                                  styleMask:NSWindowStyleMaskBorderless
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        w.contentView = root;
        c.view.now = 1768014000;
        Count end = c.view.now / 3600;
        NSMutableData *data = [NSMutableData data];
        int tokens[] = {8,  16, 26, 11, 0, 0,  0,  0,  0,  0,  9,  28,
                        42, 11, 6,  0,  0, 14, 21, 32, 46, 30, 17, 23};
        int change[] = {0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 1, 0, 0, 0, 0, 1, 2, 3, 1, 1, 1};
        for (int i = 0; i < 48; i++) {
            Hour r = {.hour = end - 71 + i,
                      .total = 17000000 + (i * 17 % 19) * 1000000,
                      .first = i,
                      .last = i + 1};
            [data appendBytes:&r length:sizeof r];
        }
        int used = 0;
        for (int i = 0; i < 24; i++) {
            if (!tokens[i])
                continue;
            Count n = tokens[i] * 1000000LL + 329171 + i * 3091;
            Hour r = {.hour = end - 23 + i,
                      .total = n,
                      .input = n / 36,
                      .output = n / 214,
                      .t3 = n * 4 / 5,
                      .seen = (end - 23 + i) * 3600 + 300,
                      .first = used,
                      .last = used + change[i],
                      .reset = (end + 55) * 3600};
            if (i == 0)
                r.boundary = r.hour * 3600;
            r.cached = n - r.output - r.input;
            if (i == 10 || i == 17)
                r.flags = Partial;
            used += change[i];
            [data appendBytes:&r length:sizeof r];
        }
        c.view.now += 1251;
        Count now = c.view.now;
        c.reports = @{@"" : data};
        c.view.data = data;
        c.view.account = data;
        c.view.stats = (ScanStats){.weekly = {c.view.now, (end + 55) * 3600, used},
                                   .shortTerm = {c.view.now, (end + 4) * 3600, 23}};
        for (int i = 0; i < 13; i++) {
            c.view.mode =
                i >= 8 ? IndexMode : (ScreenMode[]){RateMode,  UsageMode, UsageMode,  ModelsMode,
                                                    ResetMode, CurveMode, TrendsMode, TrendsMode}[i];
            c.view.source = i == 2 || i == 3 ? Claude : Codex;
            c.view.ratesOnly = i == 0;
            if (i == 3) {
                NSMutableArray *models = [NSMutableArray array];
                for (int j = 0; j < 10; j++) {
                    int n = 1000000000 / (j + 1);
                    [models addObject:@{
                        @"provider" : @[ @"codex", @"claude", @"antigravity" ][j % 3],
                        @"model" : [NSString stringWithFormat:@"example-model-%d", j + 1],
                        @"total" : @(n),
                        @"cached" : @(n * 0.94),
                        @"output" : @(n / 100)
                    }];
                }
                c.summary = @{
                    @"models" : models,
                    @"since" : @"2025-12-12",
                    @"until" : @"2026-01-10",
                    @"zone" : @"Asia/Seoul",
                    @"readAt" : @"2026-01-10T03:20:00Z"
                };
            }
            if (i == 5) {
                [w setContentSize:NSMakeSize(Width + SidebarWidth, 1593)];
                frame = root.bounds;
                NSMutableData *cycle = [NSMutableData data];
                for (int j = 0; j < 50; j++) {
                    Count n = (50 + (j / 5 * 11 % 15) + (j * 7 % 9) + (j >= 25 ? 7 : 0)) * 1000000LL;
                    Hour r = {.hour = end - 50 + j,
                              .startMS = (end - 50 + j) * 3600000,
                              .endMS = (end - 49 + j) * 3600000,
                              .total = n,
                              .cached = n * 96 / 100,
                              .output = n / 200,
                              .first = 2 * j,
                              .last = 2 * j + 2};
                    [cycle appendBytes:&r length:sizeof r];
                }
                NSMutableData *steps = [NSMutableData data];
                for (int j = 1; j < 100; j++) {
                    if (j % 19 == 3)
                        continue;
                    Count at = (end - 50) * 3600000 + j * 1800000;
                    QuotaStep r = {.from = at,
                                   .to = at + 1799000,
                                   .total = (25 + j * 17 % 13 + (j >= 50 ? 4 : 0)) * 1000000LL,
                                   .used = j + 1,
                                   .points = 1};
                    [steps appendBytes:&r length:sizeof r];
                }
                c.view.steps = steps;
                c.reports = @{@"" : cycle};
                c.view.stats = (ScanStats){.weekly = {now, (end + 55) * 3600, 100}};
            }
            if (i == 6) {
                c.view.trend.history = exampleHistory(now);
                c.view.trend.offset = 1;
                [c layout];
                [w setContentSize:NSMakeSize(Width + SidebarWidth,
                                             c.view.trendHeight - BodyTop + HeaderHeight)];
                frame = root.bounds;
            }
            if (i == 7) {
                [c changePeriod:c.trendWeek];
                [c.view trendClick:NSMakePoint(213, 332)];
                c.view.trend.pointer = NSMakePoint(491, 360);
                [w setContentSize:NSMakeSize(Width + SidebarWidth, 829)];
                frame = root.bounds;
            }
            if (i == 8) {
                c.reports = exampleScores(now);
                c.view.steps = exampleSteps(c.reports[@""]);
                NSCAssert(!c.view.scoreComparison, @"Default to tokens per 1%%");
                [c changeIndexMetric:c.indexScore];
                c.view.stats = (ScanStats){.weekly = {now, (end + 55) * 3600, 53},
                                           .shortTerm = {now, (end + 4) * 3600, 18}};
                [c layout];
                [w setContentSize:NSMakeSize(Width + SidebarWidth,
                                             c.view.scoreHeight - BodyTop + HeaderHeight)];
                frame = root.bounds;
            }
            if (i == 9) {
                [c changeIndexPeriod:c.indexHourly];
                [c.view scoreClick:NSMakePoint(94 + 12.5 * 797 / 24, 492)];
                [w setContentSize:NSMakeSize(Width + SidebarWidth,
                                             c.view.scoreHeight - BodyTop + HeaderHeight)];
                frame = root.bounds;
            }
            if (i == 10) {
                [c changeIndexPeriod:c.indexDaily];
                c.view.scoreOffset = (int)c.view.scores.days.count - 1;
                [w setContentSize:NSMakeSize(Width + SidebarWidth, 829)];
                frame = root.bounds;
            }
            if (i == 11) {
                [c changeIndexMetric:c.indexRate];
                [c move:c.latest];
                [c.view scoreClick:NSMakePoint(250, 338)];
                NSCAssert(c.view.scoreOffset > 0, @"Select a day in the rate chart");
                [c move:c.latest];
                [w setContentSize:NSMakeSize(Width + SidebarWidth, 895)];
                frame = root.bounds;
            }
            if (i == 12) {
                [c changeIndexPeriod:c.indexHourly];
                [c.view scoreClick:NSMakePoint(94 + 12.5 * 797 / 24, 338)];
                Count hour = c.view.scores.days[0].start + 12;
                NSCAssert(c.view.scoreHour == hour && stepRange(c.view.steps, hour, hour + 1).length == 3,
                          @"Hour selects three individual intervals");
                [c.view scoreClick:NSMakePoint(94 + 6.5 * 797 / 24, 338)];
                NSCAssert(c.view.scoreHour == hour, @"Ignore empty slots");
                [c changeIndexMetric:c.indexScore];
                [c changeIndexMetric:c.indexRate];
                NSCAssert(c.view.scoreHour == hour && !c.view.scoreComparison, @"Preserve selected hour");
                [w setContentSize:NSMakeSize(Width + SidebarWidth,
                                             c.view.scoreHeight - BodyTop + HeaderHeight)];
                frame = root.bounds;
            }
            [c layout];
            c.view.now = now;
            [c.view update];
            [c.view scrollPoint:NSZeroPoint];
            [root layoutSubtreeIfNeeded];
            NSBitmapImageRep *image = [root bitmapImageRepForCachingDisplayInRect:frame];
            [root cacheDisplayInRect:frame toBitmapImageRep:image];
            NSString *path = @[
                @"docs/dashboard.png", @"build/usage.png", @"build/claude.png", @"docs/models.png",
                @"docs/resets.png", @"docs/curve.png", @"docs/trends.png", @"build/hourly-trend.png",
                @"docs/index.png", @"docs/index-hourly.png", @"build/unrated.png",
                @"docs/tokens-per-percent.png", @"docs/percent-hourly.png"
            ][i];
            if (![[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path
                                                                                           atomically:YES])
                return 1;
        }
        // Exercise native actions with the same synthetic reports, including
        // state transitions that cannot be verified by looking at one image.
        [c changeIndexMetric:c.indexScore];
        [c changeIndexPeriod:c.indexDaily];
        [c move:c.latest];
        NSCAssert(c.view.scoreOffset == 0 && c.view.scores.days.count == 20, @"Latest active day");
        NSCAssert(c.view.scores.days[0].status == ScoreReady, @"Rated day");
        [c.view scoreClick:NSMakePoint(250, 492)];
        ScorePeriod *selected = c.view.scores.days[c.view.scoreOffset];
        NSCAssert(c.view.scoreOffset > 0, @"Select a historical day");
        [c changeIndexPeriod:c.indexHourly];
        NSCAssert(c.indexHourly.primary && !c.indexDaily.primary && !c.indexHourly.hidden,
                  @"Hourly controls");
        NSCAssert([c.view.scoreRange containsString:@"17:00–18:00"], @"Latest hour of selected day");
        [c.view scoreClick:NSMakePoint(94 + 10.5 * 797 / 24, 492)];
        NSCAssert(c.view.scoreHour == selected.start + 10, @"Click selects a KST hour");
        [c.view scoreClick:NSMakePoint(94 + 6.5 * 797 / 24, 492)];
        NSCAssert(c.view.scoreHour == selected.start + 10, @"A blank slot is not a zero");
        [c.view scoreClick:NSMakePoint(110, 946)];
        NSCAssert(c.view.scoreHour == selected.start + 10 && [c.view.scoreRange containsString:@"10:00"],
                  @"Model selection retains the same hour");
        NSCAssert(c.model.length && c.view.scores.days[c.view.scoreOffset].start == selected.start,
                  @"Model selection changed the target date");
        [c save:c.exportButton];
        NSCAssert([c.options itemAtIndex:3].action == NULL, @"Intervals require all models");
        [c changeIndexMetric:c.indexRate];
        NSCAssert(![c.view.scores intervals:c.view.steps forPeriod:selected hourly:NO].length,
                  @"Do not attribute account-wide intervals to one model");
        [c changeIndexMetric:c.indexScore];
        [c.view scoreClick:NSMakePoint(110, 946)];
        NSCAssert(!c.model.length, @"Clear score model");
        [c changeIndexPeriod:c.indexDaily];
        NSCAssert(c.view.scores.days[c.view.scoreOffset].start == selected.start, @"Same day after toggle");
        [c changeIndexPeriod:c.indexHourly];
        [c move:c.next];
        NSCAssert(!c.view.scoreHour && [c.view.scoreRange containsString:@"17:00"], @"Next day");
        [c move:c.latest];
        NSCAssert(!c.view.scoreOffset && !c.view.scoreHour, @"Latest hour");
        [c.view scoreClick:NSMakePoint(94 + 10.5 * 797 / 24, 492)];
        Count pinned = c.view.scoreHour;
        Reports *original = c.reports;
        c.reports = exampleScores(now + 86400);
        [c layout];
        NSCAssert(pinned && c.view.scoreHour == pinned && c.view.scoreOffset == 1,
                  @"Refresh retains the selected hour across midnight");
        [c move:c.latest];
        NSCAssert(!c.view.scoreOffset && !c.view.scoreHour, @"Resume following latest");
        c.reports = original;
        [c layout];

        NSMenuItem *command = [[NSMenuItem alloc] initWithTitle:@"Export CSV…"
                                                       action:@selector(save:)
                                                keyEquivalent:@"s"];
        [c save:command];
        NSCAssert(!c.choice && c.options.numberOfItems == 4, @"Cmd-S presents export choices");
        for (NSInteger i = 0; i < 4; i++) {
            NSMenuItem *option = [c.options itemAtIndex:i];
            [NSApp sendAction:option.action to:option.target from:option];
            NSCAssert(c.choice == i + 1, @"Export menu routing");
        }
        c.options = nil;
        [c save:c.exportButton];
        NSCAssert([[c.options itemAtIndex:1].title isEqual:@"Hourly index"], @"Toolbar hourly export");
        [c saveChoice:command];
        NSCAssert(c.choice == 4, @"Ignore an invalid format tag");
        c.view.mode = TrendsMode;
        [c layout];
        NSCAssert(!c.trendMonth.hidden && c.windowPicker.hidden && c.picker.hidden &&
                      c.indexHourly.hidden && c.indexDaily.hidden && c.indexRate.hidden &&
                      c.indexScore.hidden,
                  @"Trend controls");
        [c save:command];
        NSCAssert([[c.options itemAtIndex:1].title isEqual:@"Daily comparison"], @"Cmd-S in Trends");
        [c.view trendClick:NSMakePoint(67, 230)];
        NSCAssert(c.view.trend.day == -1, @"Return to daily comparison");
        [c.view trendClick:NSMakePoint(650, 585)];
        NSCAssert(c.view.trend.metric == InputVolume, @"Select component");
        [c.view trendClick:NSMakePoint(650, 585)];
        NSCAssert(c.view.trend.metric == TotalVolume, @"Clear component");
        [c changePeriod:c.trendMonth];
        [c move:c.latest];
        [c.view trendClick:NSMakePoint(516, 610)];
        NSCAssert(c.view.trend.offset == 1 && c.view.trend.monthly, @"Previous month");
        [c.view trendClick:NSMakePoint(96, 797)];
        NSCAssert(c.view.trend.model.length && c.view.trend.report.models.count == 1, @"Select model");
        [c.view trendClick:NSMakePoint(96, 797)];
        NSCAssert(!c.view.trend.model.length, @"Clear model");
        [c selectProvider:c.providers[Claude]];
        NSCAssert(c.view.trend.filter == Claude && c.view.source == Codex, @"Isolated provider filter");
        [c showTab:c.tabs[IndexMode]];
        NSCAssert(!c.view.trend.history && !c.view.trend.report && !c.view.trend.loading,
                  @"Release history");
        NSCAssert(c.trendMonth.hidden && !c.windowPicker.hidden && !c.picker.hidden, @"Quota controls");
        return 0;
    }
}
