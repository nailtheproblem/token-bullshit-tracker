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
            r.cached = n - r.output - r.input;
            if (i == 10 || i == 17)
                r.flags = Partial;
            used += change[i];
            [data appendBytes:&r length:sizeof r];
        }
        c.view.now += 1251;
        c.view.data = data;
        c.latest.enabled = c.next.enabled = NO;
        [c.view update];
        NSRect frame = NSMakeRect(0, 0, Width, TableY + 7 * RowHeight + 6);
        NSWindow *w = [[NSWindow alloc] initWithContentRect:frame
                                                  styleMask:NSWindowStyleMaskBorderless
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        w.contentView = c.view;
        [c.view setFrameSize:frame.size];
        NSBitmapImageRep *image = [c.view bitmapImageRepForCachingDisplayInRect:frame];
        [c.view cacheDisplayInRect:frame toBitmapImageRep:image];
        return ![[image representationUsingType:NSBitmapImageFileTypePNG
                                     properties:@{}] writeToFile:@"docs/dashboard.png" atomically:YES];
    }
}
