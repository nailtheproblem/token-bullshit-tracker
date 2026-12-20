#import "CodexResets.h"
#import "Curve.h"
#import "Dashboard.h"
#include <sys/stat.h>

@interface Controller : NSObject <NSApplicationDelegate>
@property NSWindow *window;
@property Dashboard *view;
@property NSView *root;
@property NSVisualEffectView *glass;
@property Sidebar *sidebar;
@property HeaderBar *header;
@property NSScrollView *scroll;
@property Control *collapse, *filter, *origin, *post;
@property BOOL compact;
@property Control *next, *back, *latest, *exportButton;
@property BOOL busy, pending;
@property Control *picker, *windowPicker;
@property NSArray<Control *> *providers;
@property NSDictionary *summary;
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
    _view.account = _reports[@""];
    BOOL models = _view.mode == ModelsMode, resets = _view.mode == ResetMode,
         curve = _view.mode == CurveMode;
    _view.data = _reports ? ((resets || curve) ? _view.account : (_reports[_model] ?: NSData.data)) : nil;
    _view.snapshot = _summary;
    _picker.hidden = models || resets || curve;
    _filter.hidden = _view.mode != RateMode;
    _filter.primary = _view.ratesOnly;
    _filter.image =
        [NSImage imageWithSystemSymbolName:_view.ratesOnly ? @"checkmark.square.fill" : @"square"
                  accessibilityDescription:nil];
    _filter.state = _view.ratesOnly ? NSControlStateValueOn : NSControlStateValueOff;
    _filter.needsDisplay = YES;
    _windowPicker.hidden = models || _view.source == GeminiCLI;
    _back.hidden = _next.hidden = _latest.hidden = models;
    _windowPicker.frame = NSMakeRect(resets || curve ? 810 : 545, 79, 108, 37);
    _windowPicker.enabled = _view.five || _view.stats.shortTerm.seen > 0;
    _windowPicker.toolTip = _windowPicker.enabled ? @"Switch between weekly and 5-hour quota"
                                                  : @"No 5-hour readings in the available logs";
    _windowPicker.title = _view.five ? @"5 hours" : @"Weekly";
    _windowPicker.accessibilityLabel = _windowPicker.title;
    _picker.title = _model.length               ? _model
                    : _view.source == GeminiCLI ? @"Gemini CLI"
                    : _view.source == Gemini    ? @"Antigravity · All models"
                                                : @"All models";
    _picker.accessibilityLabel = _picker.title;
    for (Control *b in _tabs) {
        b.primary = b.tag == _view.mode;
        b.enabled =
            _view.source != GeminiCLI || (b.tag != RateMode && b.tag != ResetMode && b.tag != CurveMode);
        b.needsDisplay = YES;
    }
    for (Control *b in _providers) {
        b.primary = !models && b.tag == (_view.source == GeminiCLI ? Gemini : _view.source);
        b.needsDisplay = YES;
    }
    NSData *events = boundaries(_view.account);
    NSInteger n = events.length / sizeof(Boundary);
    _view.resetIndex = MIN(_view.resetIndex, MAX(0, (int)n - 1));
    _origin.hidden = _post.hidden = YES;
    if (resets && n && _view.source == Codex) {
        Boundary b = ((const Boundary *)events.bytes)[n - 1 - _view.resetIndex];
        if (b.estimated) {
            _origin.hidden = NO;
            _origin.title = originTitle(b.origin);
            _origin.toolTip = originEvidence(b.origin);
            _origin.accessibilityLabel = [@"Reset source · " stringByAppendingString:_origin.title];
            _post.hidden = !b.postID;
            _post.tag = b.postID;
            _post.toolTip = b.postID ? [NSString stringWithFormat:@"Open the public post from %@ KST",
                                                                  stamp(b.postTime, @"MMM d, HH:mm")]
                                     : nil;
        }
    }
    [_view update];
    const Hour *a = _view.data.bytes;
    BOOL active = _view.mode == RateMode;
    _next.enabled = _latest.enabled = !models && (resets   ? _view.resetIndex > 0
                                                  : active ? _view.activeOffset > 0
                                                           : _view.offset > 0);
    _back.enabled = !models && (resets   ? _view.resetIndex + 1 < n
                                : active ? _view.activeOffset + 1 < _view.activePages
                                         : _view.data.length &&
                                               a[0].hour < _view.now / 3600 + 1 - 24 * (_view.offset + 1));
    _next.toolTip = resets ? @"More recent reset" : active ? @"Next 24 active hours" : @"Next 24 hours";
    _back.toolTip = resets ? @"Earlier reset" : active ? @"Previous 24 active hours" : @"Previous 24 hours";
    _latest.toolTip = resets ? @"Latest reset" : active ? @"Latest 24 active hours" : @"Latest 24 hours";
    if (curve) {
        NSInteger count = _view.cycles.length / sizeof(Curve);
        _next.enabled = _latest.enabled = _view.cycleIndex > 0;
        _back.enabled = _view.cycleIndex + 1 < count;
        _back.toolTip = @"Earlier quota cycle";
        _next.toolTip = @"Newer quota cycle";
        _latest.toolTip = @"Latest quota cycle";
    }
    _header.needsDisplay = _sidebar.needsDisplay = YES;
    _exportButton.enabled = curve    ? _view.cycles.length > 0
                            : models ? [_summary[@"daily"] count] > 0
                            : resets ? n > 0
                                     : _view.data.length > 0;
    _exportButton.toolTip = curve    ? @"Export usage bands or observed 1 pp intervals"
                            : models ? @"Export T3 daily totals"
                            : resets ? @"Export reset comparisons"
                                     : @"Export hourly usage";
}
- (void)showTab:(NSButton *)button {
    _view.mode = button.tag;
    [self layout];
    [_view scrollPoint:NSZeroPoint];
}
- (void)selectSource:(Provider)source model:(NSString *)model {
    if (![_model isEqual:model])
        _view.activeOffset = 0;
    _model = model;
    if (_view.source != source) {
        _view.source = source;
        _view.offset = _view.resetIndex = _view.activeOffset = 0;
        _view.cycleIndex = -1;
        _view.five = NO;
        _reports = nil;
        _view.stats = (ScanStats){0};
        _view.failed = NO;
        if (source == GeminiCLI || _view.mode == ModelsMode)
            _view.mode = UsageMode;
        setWatchSource(source);
        [self refresh];
    }
    [self layout];
}
- (void)selectProvider:(NSButton *)b {
    if (_view.mode == ModelsMode)
        _view.mode = UsageMode;
    [self selectSource:b.tag model:@""];
    [_view scrollPoint:NSZeroPoint];
}
- (void)toggleFilter:(id)sender {
    _view.ratesOnly = !_view.ratesOnly;
    _view.activeOffset = 0;
    [self layout];
    [_view scrollPoint:NSZeroPoint];
}
- (void)toggleWindow:(id)sender {
    _view.five = !_view.five;
    _view.resetIndex = 0;
    _view.cycleIndex = -1;
    [_view scrollPoint:NSZeroPoint];
    _reports = nil;
    [self refresh];
    [self layout];
}
- (void)choose:(NSMenuItem *)item {
    [self selectSource:item.tag model:item.representedObject];
    [_view scrollPoint:NSZeroPoint];
}
- (void)openPost:(Control *)button {
    if (button.tag > 0)
        [NSWorkspace.sharedWorkspace
            openURL:[NSURL URLWithString:[NSString stringWithFormat:@"https://x.com/thsottiaux/status/%ld",
                                                                    (long)button.tag]]];
}
- (void)markSource:(NSMenuItem *)item {
    NSArray *key = item.representedObject;
    if (saveCodexOrigin([key[0] longLongValue], [key[1] boolValue], (ResetOrigin)item.tag))
        [self refresh];
    else {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"The reset label could not be saved.";
        [alert beginSheetModalForWindow:_window completionHandler:nil];
    }
}
- (void)sourceMenu:(Control *)sender {
    NSData *list = boundaries(_view.account);
    NSInteger i = (NSInteger)(list.length / sizeof(Boundary)) - 1 - _view.resetIndex;
    if (i < 0 || _view.source != Codex)
        return;
    Boundary b = ((const Boundary *)list.bytes)[i];
    if (!b.estimated)
        return;
    NSMenu *menu = [NSMenu new];
    ResetOrigin selection = b.noManual                                            ? OriginNoManual
                            : b.origin >= OriginBanked && b.origin <= OriginOther ? b.origin
                                                                                  : OriginUnknown;
    for (NSNumber *entry in
         @[ @(OriginUnknown), @(OriginNoManual), @(OriginBanked), @(OriginOpenAI), @(OriginOther) ]) {
        ResetOrigin o = entry.intValue;
        NSString *title = o == OriginUnknown ? @"Automatic" : originTitle(o);
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(markSource:) keyEquivalent:@""];
        item.target = self;
        item.tag = o;
        item.state = o == selection ? NSControlStateValueOn : NSControlStateValueOff;
        item.representedObject = @[ @(b.at), @(_view.five) ];
    }
    [menu popUpMenuPositioningItem:nil
                        atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 3)
                            inView:sender];
}
- (void)showPicker:(NSButton *)sender {
    NSMenu *menu = [NSMenu new];
    NSArray *sources = _view.source >= Gemini ? @[ @(Gemini), @(GeminiCLI) ] : @[ @(_view.source) ];
    for (NSNumber *choice in sources) {
        Provider provider = choice.integerValue;
        if (menu.numberOfItems)
            [menu addItem:NSMenuItem.separatorItem];
        NSString *name = provider == Gemini ? @"Antigravity" : providerTitle(provider);
        if (@available(macOS 14.0, *))
            [menu addItem:[NSMenuItem sectionHeaderWithTitle:name]];
        else
            [menu addItemWithTitle:name action:nil keyEquivalent:@""].enabled = NO;
        NSArray *keys = provider == _view.source && _reports.count
                            ? [_reports.allKeys sortedArrayUsingSelector:@selector(compare:)]
                            : @[ @"" ];
        for (NSString *model in keys) {
            NSMenuItem *item = [menu
                addItemWithTitle:model.length ? model : [name stringByAppendingString:@" · All models"]
                          action:@selector(choose:)
                   keyEquivalent:@""];
            item.target = self;
            item.tag = provider;
            item.representedObject = model;
            item.state = provider == _view.source && [model isEqual:_model] ? NSControlStateValueOn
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
    _view.loading = YES;
    Provider source = _view.source;
    BOOL five = _view.five;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            ScanStats stats;
            NSData *steps = nil;
            Reports *reports = scan(source, five, &stats, &steps);
            NSDictionary *summary = t3Summary();
            dispatch_async(dispatch_get_main_queue(), ^{
                self.busy = NO;
                self.view.loading = NO;
                if (source == self.view.source && five == self.view.five) {
                    ScanStats old = self.view.stats;
                    if (source == Codex)
                        monitorCodexCredits(stats, ^{
                            if (self.view.source == Codex)
                                [self refresh];
                        });
                    if (![reports isEqual:self.reports] || ![summary isEqual:self.summary] ||
                        ![steps isEqual:self.view.steps] || self.view.failed != (stats.errors != 0) ||
                        old.quotaError != stats.quotaError || old.weekly.seen != stats.weekly.seen ||
                        old.creditTime != stats.creditTime || old.shortTerm.seen != stats.shortTerm.seen) {
                        if (!self.reports && source == GeminiCLI && reports[@""].length) {
                            NSData *all = reports[@""];
                            const Hour *a = all.bytes;
                            self.view.offset = MAX(
                                0, (int)((time(NULL) / 3600 - a[all.length / sizeof(Hour) - 1].hour) / 24));
                        }
                        self.view.steps = steps;
                        self.reports = reports;
                        self.view.stats = stats;
                        self.summary = summary;
                        self.view.failed = stats.errors != 0;
                        [self layout];
                    }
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
    if (_view.mode == CurveMode)
        _view.cycleIndex = b.tag ? MAX(0, _view.cycleIndex + (int)b.tag) : 0;
    else if (_view.mode == ResetMode)
        _view.resetIndex = b.tag ? MAX(0, _view.resetIndex + (int)b.tag) : 0;
    else if (_view.mode == RateMode)
        _view.activeOffset = b.tag ? MAX(0, _view.activeOffset + (int)b.tag) : 0;
    else
        _view.offset = b.tag ? MAX(0, _view.offset + (int)b.tag) : 0;
    [self layout];
    [_view scrollPoint:NSZeroPoint];
}
- (void)save:(id)sender {
    if (!_exportButton.enabled)
        return;
    NSSavePanel *p = [NSSavePanel savePanel];
    BOOL models = _view.mode == ModelsMode, resets = _view.mode == ResetMode,
         curve = _view.mode == CurveMode;
    if (curve && ![sender isKindOfClass:NSMenuItem.class]) {
        NSMenu *menu = [NSMenu new];
        for (NSString *name in @[ @"Usage bands", @"Observed 1 pp intervals", @"Hourly evidence" ]) {
            NSMenuItem *item = [menu addItemWithTitle:name action:@selector(save:) keyEquivalent:@""];
            item.target = self;
            item.tag = menu.numberOfItems;
            if (item.tag == 2 && !_view.steps.length)
                item.action = NULL;
        }
        [menu popUpMenuPositioningItem:nil
                            atLocation:NSMakePoint(0, NSHeight(_exportButton.bounds) + 3)
                                inView:_exportButton];
        return;
    }
    BOOL steps = curve && [sender isKindOfClass:NSMenuItem.class] && [sender tag] == 2;
    BOOL evidence = curve && [sender isKindOfClass:NSMenuItem.class] && [sender tag] == 3;
    NSString *contents = evidence ? csv(_view.account, _view.five)
                         : steps  ? stepCSV(_view.steps)
                         : curve  ? curveCSV(_view.cycles)
                         : models ? t3CSV(_view.snapshot)
                         : resets ? resetCSV(_view.account, _view.now)
                                  : csv(_view.data, _view.five);
    p.nameFieldStringValue = models
                                 ? @"t3-models.csv"
                                 : [NSString stringWithFormat:@"%@-%@-%@.csv", providerName(_view.source),
                                                              _view.five ? @"5h" : @"weekly",
                                                              evidence ? @"evidence"
                                                              : steps  ? @"steps"
                                                              : resets ? @"resets"
                                                              : curve  ? @"curve"
                                                                       : @"usage"];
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
               rect:(NSRect)rect
               kind:(ButtonKind)kind
             action:(SEL)action
                tag:(int)tag {
    Control *b = [[Control alloc] initWithFrame:rect];
    b.title = name;
    b.target = self;
    b.action = action;
    b.tag = tag;
    b.kind = kind;
    if (symbol)
        b.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tip];
    b.bordered = NO;
    b.toolTip = tip;
    b.accessibilityLabel = tip;
    NSView *parent = kind == NavigationButton || kind == ProviderButton ? _sidebar : _header;
    [parent addSubview:b];
    return b;
}
- (void)setup {
    _view = [[Dashboard alloc] initWithFrame:NSMakeRect(0, 0, Width, 744)];
    _sidebar = [[Sidebar alloc] initWithFrame:NSMakeRect(0, 0, SidebarWidth, 800)];
    _header = [[HeaderBar alloc] initWithFrame:NSMakeRect(SidebarWidth, 0, Width, HeaderHeight)];
#ifdef PREVIEW
    _sidebar.logo = [[NSImage alloc] initWithContentsOfFile:@"build/Icon.iconset/icon_128x128.png"];
#else
    _sidebar.logo = [NSImage imageNamed:@"DetectorLogo"];
#endif
    _sidebar.dashboard = _header.dashboard = _view;
    _back = [self button:@""
                  symbol:@"chevron.left"
                     tip:@"Previous"
                    rect:NSMakeRect(29, 82, 32, 31)
                    kind:PagerButton
                  action:@selector(move:)
                     tag:1];
    _latest = [self button:@"Latest"
                    symbol:nil
                       tip:@"Latest"
                      rect:NSMakeRect(62, 82, 62, 31)
                      kind:PagerButton
                    action:@selector(move:)
                       tag:0];
    _next = [self button:@""
                  symbol:@"chevron.right"
                     tip:@"Next"
                    rect:NSMakeRect(126, 82, 33, 31)
                    kind:PagerButton
                  action:@selector(move:)
                     tag:-1];
    _collapse = [self button:@""
                      symbol:@"sidebar.left"
                         tip:@"Toggle sidebar"
                        rect:NSMakeRect(19, 21, 38, 37)
                        kind:SidebarButton
                      action:@selector(toggleSidebar:)
                         tag:0];
    [self button:@""
          symbol:@"arrow.clockwise"
             tip:@"Refresh usage"
            rect:NSMakeRect(743, 21, 38, 37)
            kind:ActionButton
          action:@selector(refresh)
             tag:0];
    _exportButton = [self button:@"Export CSV"
                          symbol:@"arrow.down.to.line"
                             tip:@"Export usage"
                            rect:NSMakeRect(788, 21, 130, 37)
                            kind:ActionButton
                          action:@selector(save:)
                             tag:0];
    _exportButton.primary = YES;
    _filter = [self button:@"Rates only"
                    symbol:@"square"
                       tip:@"Show only active hours with a measurable change in quota"
                      rect:NSMakeRect(606, 21, 126, 37)
                      kind:FilterButton
                    action:@selector(toggleFilter:)
                       tag:0];
    __weak Controller *weakController = self;
    _view.openReset = ^(Count at) {
        Controller *controller = weakController;
        NSData *b = boundaries(controller.view.account);
        const Boundary *points = b.bytes;
        NSInteger n = b.length / sizeof(Boundary);
        for (int i = 0; i < n; i++) {
            if (points[i].at != at)
                continue;
            controller.view.resetIndex = (int)n - 1 - i;
            [controller showTab:controller.tabs[ResetMode]];
            break;
        }
    };
    _origin = [self button:@""
                    symbol:@"tag"
                       tip:@"Reset source"
                      rect:NSMakeRect(397, 79, 250, 37)
                      kind:ModelButton
                    action:@selector(sourceMenu:)
                       tag:0];
    _post = [self button:@"View post"
                  symbol:@"arrow.up.right.square"
                     tip:@"Open announcement"
                    rect:NSMakeRect(655, 79, 132, 37)
                    kind:ActionButton
                  action:@selector(openPost:)
                     tag:0];
    _model = @"";
    _view.cycleIndex = -1;
    _view.mode = UsageMode;
    NSMutableArray *tabs = [NSMutableArray array], *providers = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        Control *b = [self button:providerTitle(i)
                           symbol:nil
                              tip:providerTitle(i)
                             rect:NSMakeRect(13, 370 + 42 * i, SidebarWidth - 26, 40)
                             kind:ProviderButton
                           action:@selector(selectProvider:)
                              tag:i];
        if (i == Codex) {
#ifdef PREVIEW
            NSString *path = @"assets/OpenAI-Blossom-White.svg";
#else
            NSString *path = [NSBundle.mainBundle pathForResource:@"OpenAI-Blossom-White" ofType:@"svg"];
#endif
            b.image = [[NSImage alloc] initWithContentsOfFile:path];
            b.toolTip = @"ChatGPT · Codex usage and limits";
        }
        [providers addObject:b];
    }
    _providers = providers;
    NSArray *titles = @[ @"Overview", @"Tokens / 1 pp", @"T3 models", @"Reset history", @"Quota analysis" ];
    NSArray *icons = @[
        @"square.grid.2x2", @"chart.bar", @"square.stack.3d.up", @"clock.arrow.circlepath",
        @"chart.xyaxis.line"
    ];
    for (int i = 0; i < 5; i++) {
        int row = (int[]){0, 1, 4, 3, 2}[i];
        Control *tab = [self button:titles[i]
                             symbol:icons[i]
                                tip:titles[i]
                               rect:NSMakeRect(13, 104 + 42 * row, SidebarWidth - 26, 40)
                               kind:NavigationButton
                             action:@selector(showTab:)
                                tag:i];
        [tabs addObject:tab];
    }
    _tabs = tabs;
    _windowPicker = [self button:@""
                          symbol:@"arrow.left.arrow.right"
                             tip:@"Switch weekly and five-hour quota"
                            rect:NSMakeRect(545, 79, 108, 37)
                            kind:ActionButton
                          action:@selector(toggleWindow:)
                             tag:0];
    _picker = [self button:@""
                    symbol:@"cube"
                       tip:@"Select model or Gemini source"
                      rect:NSMakeRect(660, 79, 258, 37)
                      kind:ModelButton
                    action:@selector(showPicker:)
                       tag:0];
    [self layout];
}
- (void)positionPanels {
    CGFloat width = _compact ? RailWidth : SidebarWidth;
    CGFloat height = NSHeight(_root.bounds);
    _glass.frame = _sidebar.frame = NSMakeRect(0, 0, width, height);
    _header.frame = NSMakeRect(width, height - HeaderHeight, Width, HeaderHeight);
    _scroll.frame = NSMakeRect(width, 0, Width, height - HeaderHeight);
    _sidebar.needsDisplay = YES;
}
- (NSView *)workspace:(CGFloat)height {
    CGFloat width = Width + (_compact ? RailWidth : SidebarWidth);
    _root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    _root.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _glass = [[NSVisualEffectView alloc] initWithFrame:_sidebar.frame];
    _glass.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    _glass.material = NSVisualEffectMaterialSidebar;
    _glass.state = NSVisualEffectStateFollowsWindowActiveState;
    _sidebar.autoresizingMask = _glass.autoresizingMask = NSViewHeightSizable;
    _header.autoresizingMask = NSViewMinYMargin;
    _scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scroll.hasVerticalScroller = YES;
    _scroll.scrollerStyle = NSScrollerStyleOverlay;
    _scroll.drawsBackground = YES;
    _scroll.backgroundColor = Base;
    _scroll.autoresizingMask = NSViewHeightSizable;
    _scroll.automaticallyAdjustsContentInsets = NO;
    [self positionPanels];
    _scroll.documentView = _view;
    for (NSView *part in @[ _glass, _sidebar, _header, _scroll ])
        [_root addSubview:part];
    [_view scrollPoint:NSZeroPoint];
    return _root;
}
- (void)constrainWidth {
    CGFloat width = Width + (_compact ? RailWidth : SidebarWidth);
    _window.contentMinSize = NSMakeSize(Width + RailWidth, 510);
    _window.contentMaxSize =
        NSMakeSize(Width + SidebarWidth, HeaderHeight + TableY + 24 * RowHeight + 82 - BodyTop);
    NSRect frame = _window.frame;
    frame.size.width = width;
    NSRect visible = _window.screen.visibleFrame;
    if (NSWidth(visible) > 0)
        frame.origin.x = MAX(NSMinX(visible), MIN(NSMaxX(visible) - width, NSMinX(frame)));
    [_window setFrame:frame display:YES];
    _window.contentMinSize = NSMakeSize(width, 510);
    _window.contentMaxSize = NSMakeSize(width, _window.contentMaxSize.height);
    [self positionPanels];
}
- (void)toggleSidebar:(id)sender {
    _compact = !_compact;
    [self constrainWidth];
    [NSUserDefaults.standardUserDefaults setBool:_compact forKey:@"CompactSidebar"];
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    [self setup];
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"ShowRates"]) {
        _view.mode = RateMode;
        _view.ratesOnly = [NSUserDefaults.standardUserDefaults boolForKey:@"RatesOnly"];
    }
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"ShowCurve"])
        _view.mode = CurveMode;
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    CGFloat height = MIN(816, NSHeight(screen) - 32);
    _compact = [NSUserDefaults.standardUserDefaults boolForKey:@"CompactSidebar"] ||
               NSWidth(screen) < Width + SidebarWidth;
    NSView *content = [self workspace:height];
    _window =
        [[NSWindow alloc] initWithContentRect:content.frame
                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable |
                                              NSWindowStyleMaskFullSizeContentView
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    _window.titleVisibility = NSWindowTitleHidden;
    _window.titlebarAppearsTransparent = YES;
    _window.opaque = NO;
    _window.backgroundColor = NSColor.clearColor;
    _window.releasedWhenClosed = NO;
    _window.title = product;
    _window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _window.contentView = content;
    [self constrainWidth];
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
                                          if (self.view.source == Codex)
                                              monitorCodexCredits(self.view.stats, ^{
                                                  if (self.view.source == Codex)
                                                      [self refresh];
                                              });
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
        app.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        NSMenu *bar = [NSMenu new], *menu = [NSMenu new];
        NSMenuItem *item = [bar addItemWithTitle:product action:nil keyEquivalent:@""];
        item.submenu = menu;
        [menu addItemWithTitle:@"Toggle Sidebar" action:@selector(toggleSidebar:) keyEquivalent:@"\\"]
            .target = controller;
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
