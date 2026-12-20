// Render the actual view with deterministic synthetic rows. No local session access.
#define PREVIEW
#import "../src/App.m"
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        Controller *c = [Controller new];
        [c setup];
        c.view.now = 1768014000;
        Count end = c.view.now / 3600;
        NSMutableData *data = [NSMutableData data];
        int tokens[] = {8,  16, 26, 11, 0, 0,  0,  0,  0,  0,  9,  28,
                        42, 11, 6,  0,  0, 14, 21, 32, 46, 30, 17, 23};
        int change[] = {0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 1, 0, 0, 0, 0, 1, 2, 3, 1, 1, 1};
        for (int i = 0; i < 48; i++) {
            Hour r = {.hour = end - 71 + i, .total = 25000000, .first = 0, .last = 1};
            [data appendBytes:&r length:sizeof r];
        }
        int used = 24;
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
        c.reports = @{@"" : data};
        c.view.data = data;
        c.view.account = data;
        c.view.stats = (ScanStats){.weekly = {c.view.now, (end + 55) * 3600, used},
                                   .shortTerm = {c.view.now, (end + 4) * 3600, 23}};
        c.view.mode = RateMode;
        c.tabs[0].primary = NO;
        c.tabs[1].primary = YES;
        c.windowPicker.enabled = YES;
        c.exportButton.enabled = YES;
        c.back.enabled = YES;
        c.latest.enabled = c.next.enabled = NO;
        [c.view update];
        NSRect frame = NSMakeRect(0, 0, Width, ToolbarHeight + TableY + 7 * RowHeight + 6);
        NSWindow *w = [[NSWindow alloc] initWithContentRect:frame
                                                  styleMask:NSWindowStyleMaskBorderless
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        w.contentView = c.view;
        [c.view setFrameSize:frame.size];
        for (int i = 0; i < 5; i++) {
            if (i == 1) {
                c.view.mode = UsageMode;
                c.tabs[0].primary = YES;
                c.tabs[1].primary = NO;
            } else if (i == 2) {
                c.view.source = Claude;
                c.providers[0].primary = NO;
                c.providers[1].primary = YES;
                c.picker.title = @"All models";
            } else if (i == 3) {
                c.tabs[0].primary = NO;
                c.tabs[2].primary = YES;
                c.view.mode = ModelsMode;
                c.windowPicker.hidden = YES;
                c.picker.hidden = YES;
                c.back.enabled = NO;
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
                c.view.snapshot = @{
                    @"models" : models,
                    @"since" : @"2025-12-12",
                    @"until" : @"2026-01-10",
                    @"zone" : @"Asia/Seoul",
                    @"readAt" : @"2026-01-10T03:20:00Z"
                };
            }
            if (i == 4) {
                c.view.mode = ResetMode;
                c.tabs[2].primary = NO;
                c.tabs[3].primary = YES;
                c.windowPicker.hidden = NO;
            }
            [c.view update];
            [c.view setFrameSize:frame.size];
            NSBitmapImageRep *image = [c.view bitmapImageRepForCachingDisplayInRect:frame];
            [c.view cacheDisplayInRect:frame toBitmapImageRep:image];
            NSString *path = @[
                @"docs/dashboard.png", @"build/usage.png", @"build/claude.png", @"docs/models.png",
                @"docs/resets.png"
            ][i];
            if (![[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path
                                                                                           atomically:YES])
                return 1;
        }
        return 0;
    }
}
