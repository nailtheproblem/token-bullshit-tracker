// Render the actual view with deterministic synthetic rows. No local session access.
#define PREVIEW
#import "../src/App.m"
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        Controller *c = [Controller new];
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
        for (int i = 0; i < 6; i++) {
            c.view.mode =
                (ScreenMode[]){RateMode, UsageMode, UsageMode, ModelsMode, ResetMode, CurveMode}[i];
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
                                   .used = j + 1};
                    [steps appendBytes:&r length:sizeof r];
                }
                c.view.steps = steps;
                c.reports = @{@"" : cycle};
                c.view.stats = (ScanStats){.weekly = {now, (end + 55) * 3600, 100}};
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
                @"docs/resets.png", @"docs/curve.png"
            ][i];
            if (![[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path
                                                                                           atomically:YES])
                return 1;
        }
        return 0;
    }
}
