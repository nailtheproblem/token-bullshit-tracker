#import "Dashboard.h"
#include <sys/stat.h>

@interface Controller : NSObject <NSApplicationDelegate>
@property NSWindow *window;
@property Dashboard *view;
@property Control *next, *back, *latest, *exportButton;
@property BOOL busy, pending;
@end
@implementation Controller
- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)application {
    return YES;
}
- (void)applicationDidBecomeActive:(NSNotification *)note {
    if (self.view.data)
        [self refresh];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
    return YES;
}
- (void)layout {
    _view.now = time(NULL);
    [_view update];
    const Hour *a = _view.data.bytes;
    _next.enabled = _latest.enabled = _view.offset > 0;
    _back.enabled = _view.data.length && a[0].hour < _view.now / 3600 + 1 - 24 * (_view.offset + 1);
    _exportButton.enabled = _view.data.length > 0;
}
- (void)refresh {
    if (_busy) {
        _pending = YES;
        return;
    }
    _busy = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            ScanStats stats;
            NSData *rows = scan(codexHome(), cachePath(), &stats);
            dispatch_async(dispatch_get_main_queue(), ^{
                self.busy = NO;
                if (![rows isEqualToData:self.view.data] || self.view.failed != (stats.errors != 0)) {
                    self.view.data = rows;
                    self.view.failed = stats.errors != 0;
                    [self layout];
                }
                if (self.pending) {
                    self.pending = NO;
                    [self refresh];
                }
            });
        }
    });
}
- (void)move:(NSButton *)b {
    _view.offset = b.tag ? MAX(0, _view.offset + (int)b.tag) : 0;
    [self layout];
}
- (void)save:(id)sender {
    NSSavePanel *p = [NSSavePanel savePanel];
    p.nameFieldStringValue = @"token-usage.csv";
    [p beginSheetModalForWindow:_window
              completionHandler:^(NSModalResponse result) {
                  if (result != NSModalResponseOK)
                      return;
                  NSError *error = nil;
                  if (![csv(self.view.data) writeToURL:p.URL
                                            atomically:YES
                                              encoding:NSUTF8StringEncoding
                                                 error:&error])
                      [NSApp presentError:error];
              }];
}
- (Control *)button:(NSString *)name
             symbol:(NSString *)symbol
                tip:(NSString *)tip
                  x:(int)x
              width:(int)width
             action:(SEL)action
                tag:(int)tag {
    Control *b = [[Control alloc] initWithFrame:NSMakeRect(x, 24, width, 36)];
    b.title = name;
    b.target = self;
    b.action = action;
    b.tag = tag;
    if (symbol)
        b.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tip];
    b.bordered = NO;
    b.toolTip = tip;
    b.accessibilityLabel = tip;
    [_view addSubview:b];
    return b;
}
- (void)setup {
    _view = [[Dashboard alloc] initWithFrame:NSMakeRect(0, 0, Width, 744)];
    _back = [self button:@""
                  symbol:@"chevron.left"
                     tip:@"Previous 24 hours"
                       x:579
                   width:37
                  action:@selector(move:)
                     tag:1];
    _latest = [self button:@"Latest"
                    symbol:nil
                       tip:@"Latest 24 hours"
                         x:620
                     width:65
                    action:@selector(move:)
                       tag:0];
    _next = [self button:@""
                  symbol:@"chevron.right"
                     tip:@"Next 24 hours"
                       x:689
                   width:37
                  action:@selector(move:)
                     tag:-1];
    [self button:@""
          symbol:@"arrow.clockwise"
             tip:@"Refresh usage"
               x:738
           width:37
          action:@selector(refresh)
             tag:0];
    _exportButton = [self button:@"Export CSV"
                          symbol:@"arrow.down.to.line"
                             tip:@"Export all hourly records"
                               x:786
                           width:132
                          action:@selector(save:)
                             tag:0];
    _exportButton.primary = YES;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    [self setup];
    CGFloat height = MIN(786, NSScreen.mainScreen.visibleFrame.size.height - 62);
    _window =
        [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, Width, height)
                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    _window.contentMinSize = NSMakeSize(Width, 420);
    _window.contentMaxSize = NSMakeSize(Width, TableY + 24 * RowHeight + 82);
    _window.titleVisibility = NSWindowTitleHidden;
    _window.titlebarAppearsTransparent = YES;
    _window.backgroundColor = rgb(0x10151d);
    _window.releasedWhenClosed = NO;
    _window.title = product;
    _window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:_window.contentView.bounds];
    scroll.hasVerticalScroller = YES;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    scroll.drawsBackground = NO;
    scroll.documentView = _view;
    _window.contentView = scroll;
    [self layout];
    [_view scrollPoint:NSZeroPoint];
    [_window center];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    startWatching(^{
        [self refresh];
    });
    [NSTimer scheduledTimerWithTimeInterval:60
                                    repeats:YES
                                      block:^(NSTimer *timer) {
                                          [self layout];
                                      }];
    [self refresh];
}
@end
#ifndef PREVIEW
int main(int argc, char **argv) {
    @autoreleasepool {
        umask(0077);
        NSApplication *app = NSApplication.sharedApplication;
        Controller *controller = [Controller new];
        app.delegate = controller;
        NSMenu *bar = [NSMenu new], *menu = [NSMenu new];
        NSMenuItem *item = [bar addItemWithTitle:product action:nil keyEquivalent:@""];
        item.submenu = menu;
        [menu addItemWithTitle:@"Refresh" action:@selector(refresh) keyEquivalent:@"r"].target = controller;
        [menu addItemWithTitle:@"Export CSV…" action:@selector(save:) keyEquivalent:@"s"].target =
            controller;
        [menu addItemWithTitle:@"Close Window" action:@selector(performClose:) keyEquivalent:@"w"];
        [menu addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
        app.mainMenu = bar;
        [app run];
        return 0;
    }
}
#endif
