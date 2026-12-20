#import "Dashboard.h"
#include <sys/stat.h>

@interface Controller : NSObject <NSApplicationDelegate>
@property NSWindow *window;
@property Dashboard *view;
@property Control *next, *back, *latest, *exportButton;
@property BOOL busy, pending;
@property Control *picker;
@property NSArray<Control *> *tabs;
@property Reports *reports;
@property NSString *model;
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
    _view.data = _reports ? (_reports[_model] ?: [NSData data]) : nil;
    BOOL snapshot = _view.mode == ModelsMode;
    _picker.hidden = snapshot;
    _picker.title = [NSString stringWithFormat:@"%@   /   %@", _view.claude ? @"Claude Code" : @"Codex",
                                               _model.length ? _model : @"All models"];
    _picker.accessibilityLabel = _picker.title;
    _picker.needsDisplay = YES;
    for (Control *button in _tabs) {
        button.primary = button.tag == _view.mode;
        button.enabled = YES;
        if (button.tag == RateMode)
            button.toolTip = _view.claude ? @"Switch to Codex for observed weekly quota changes"
                                          : @"Tokens per percentage point of weekly Codex quota";
        button.needsDisplay = YES;
    }
    [_view update];
    const Hour *a = _view.data.bytes;
    _next.enabled = _latest.enabled = !snapshot && _view.offset > 0;
    _back.enabled =
        !snapshot && _view.data.length && a[0].hour < _view.now / 3600 + 1 - 24 * (_view.offset + 1);
    _exportButton.enabled = snapshot ? [_view.snapshot[@"daily"] count] > 0 : _view.data.length > 0;
    _exportButton.toolTip =
        snapshot ? @"Export daily T3 model totals" : @"Export all hours for the selected source and model";
}
- (void)showTab:(NSButton *)button {
    if (button.tag == RateMode && _view.claude)
        [self selectSource:NO model:@""];
    _view.mode = button.tag;
    [self layout];
    [_view scrollPoint:NSZeroPoint];
}
- (void)selectSource:(BOOL)claude model:(NSString *)model {
    BOOL changed = _view.claude != claude;
    _model = model;
    if (changed) {
        _view.claude = claude;
        _view.offset = 0;
        _reports = nil;
        if (claude)
            _view.mode = UsageMode;
        setWatchSource(claude);
        [self refresh];
    }
    [self layout];
}
- (void)choose:(NSMenuItem *)item {
    [self selectSource:item.tag model:item.representedObject];
}
- (void)showPicker:(NSButton *)sender {
    NSMenu *menu = [NSMenu new];
    for (int provider = 0; provider < 2; provider++) {
        if (provider)
            [menu addItem:NSMenuItem.separatorItem];
        NSString *name = provider ? @"Claude Code" : @"Codex";
        if (@available(macOS 14.0, *)) {
            [menu addItem:[NSMenuItem sectionHeaderWithTitle:name]];
        } else {
            [menu addItemWithTitle:name action:nil keyEquivalent:@""].enabled = NO;
        }
        NSMutableSet *choices = [NSMutableSet setWithObject:@""];
        if (provider == _view.claude && _reports.count) {
            [choices addObjectsFromArray:_reports.allKeys];
            [choices addObject:_model];
        } else {
            for (NSDictionary *row in _view.snapshot[@"models"]) {
                if ([row[@"provider"] isEqual:provider ? @"claude" : @"codex"])
                    [choices addObject:row[@"model"]];
            }
        }
        NSArray *keys = [choices.allObjects sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *model in keys) {
            NSMenuItem *item = [menu addItemWithTitle:model.length ? model : @"All models"
                                               action:@selector(choose:)
                                        keyEquivalent:@""];
            item.target = self;
            item.tag = provider;
            item.representedObject = model;
            item.state = provider == _view.claude && [model isEqual:_model] ? NSControlStateValueOn
                                                                            : NSControlStateValueOff;
        }
    }
    [menu popUpMenuPositioningItem:nil
                        atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 3)
                            inView:sender];
}
- (void)refresh {
    if (_busy) {
        _pending = YES;
        return;
    }
    _busy = YES;
    BOOL claude = _view.claude;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            ScanStats stats;
            Reports *reports = scan(claude, &stats);
            NSDictionary *snapshot = t3Summary();
            dispatch_async(dispatch_get_main_queue(), ^{
                self.busy = NO;
                if (claude == self.view.claude &&
                    (![reports isEqual:self.reports] || ![snapshot isEqual:self.view.snapshot] ||
                     self.view.failed != (stats.errors != 0))) {
                    self.reports = reports;

                    self.view.snapshot = snapshot;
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
    BOOL models = _view.mode == ModelsMode;
    NSString *contents = models ? t3CSV(_view.snapshot) : csv(_view.data);
    p.nameFieldStringValue = models ? @"t3-models.csv" : @"token-usage.csv";
    [p beginSheetModalForWindow:_window
              completionHandler:^(NSModalResponse result) {
                  if (result != NSModalResponseOK)
                      return;
                  NSError *error = nil;
                  if (![contents writeToURL:p.URL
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
    _model = @"";
    _view.mode = RateMode;
    NSMutableArray *tabs = [NSMutableArray array];
    NSArray *titles = @[ @"Usage", @"Tokens / 1 pp", @"T3 models" ];
    NSArray *tips = @[
        @"Hourly token counts", @"Tokens per percentage point of weekly Codex quota",
        @"Provider and model totals from the latest T3 Code snapshot"
    ];
    int x = 27;
    for (int i = 0; i < 3; i++) {
        int width = (int[]){75, 117, 105}[i];
        Control *tab = [self button:titles[i]
                             symbol:nil
                                tip:tips[i]
                                  x:x
                              width:width
                             action:@selector(showTab:)
                                tag:i];
        tab.frame = NSMakeRect(x, 78, width, 34);
        x += width + 6;
        [tabs addObject:tab];
    }
    _tabs = tabs;
    _picker = [self button:@""
                    symbol:@"chevron.down"
                       tip:@"Select a provider or recorded model"
                         x:564
                     width:354
                    action:@selector(showPicker:)
                       tag:0];
    _picker.frame = NSMakeRect(564, 78, 354, 34);
    [self layout];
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
    _window.contentMaxSize = NSMakeSize(Width, ToolbarHeight + TableY + 24 * RowHeight + 82);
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
