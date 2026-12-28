#import "CodexResets.h"
#import "Curve.h"
#import "Dashboard.h"
#import "ScoreView.h"
#import "TrendView.h"
#include <sys/stat.h>

@interface Controller : NSObject <NSApplicationDelegate>
@property NSWindow *window;
@property Control *indexDaily, *indexHourly, *indexRate, *indexScore;
@property Control *trendWeek, *trendMonth, *trendMetric, *trendSource, *trendModel;
@property NSArray<Control *> *trendControls;
@property NSOperationQueue *historyQueue;
@property NSBlockOperation *historyJob;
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
@property Count anchorDay, codexScanHour;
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
- (void)loadHistory {
    if (_view.mode != TrendsMode || _historyJob)
        return;
    if (!_historyQueue) {
        _historyQueue = [NSOperationQueue new];
        _historyQueue.maxConcurrentOperationCount = 1;
        _historyQueue.qualityOfService = NSQualityOfServiceUtility;
    }
    TrendState *t = _view.trend;
    t.loading = YES;
    t.progress = @"Checking local files…";
    [_view setNeedsDisplay:YES];
    NSBlockOperation *job = [NSBlockOperation new];
    _historyJob = job;
    __weak NSBlockOperation *weakJob = job;
    [job addExecutionBlock:^{
        @autoreleasepool {
            NSBlockOperation *task = weakJob;
            __block double next = 0;
            History *history = readHistory(
                AllSources,
                ^BOOL {
                    return task.cancelled;
                },
                ^(Provider source, int files, Count bytes) {
                    double now = NSProcessInfo.processInfo.systemUptime;
                    if (now < next)
                        return;
                    next = now + .3;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (self.historyJob != task)
                            return;
                        t.progress = [NSString stringWithFormat:@"%@   ·   %d files   ·   %.2f GB read",
                                                                providerTitle(source), files, bytes / 1e9];
                        self.view.needsDisplay = YES;
                    });
                });
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.historyJob != task)
                    return;
                self.historyJob = nil;
                t.loading = NO;
                t.history = history;
                t.readHour = time(NULL) / 3600;
                t.progress = nil;
                t.report = nil;
                [self layout];
            });
        }
    }];
    [_historyQueue addOperation:job];
}
- (void)refreshAction {
    if (_view.mode == TrendsMode)
        [self loadHistory];
    else {
        if (_view.source == Codex)
            refreshCodexSpeeds();
        [self refresh];
    }
}
- (void)layoutTrends {
    TrendState *t = _view.trend;
    [t update:_view.now];
    _trendWeek.primary = !t.monthly;
    _trendMonth.primary = t.monthly;
    _trendWeek.state = !t.monthly;
    _trendMonth.state = t.monthly;
    _trendMetric.title = metricName(t.metric);
    _trendSource.title = t.filter == AllSources ? @"All providers" : providerTitle(t.filter);
    _trendModel.title = t.model.length ? t.model : @"All models";
    for (Control *b in _trendControls) {
        b.needsDisplay = YES;
        b.accessibilityLabel = b.title;
    }
    _trendModel.enabled = t.history.series.count > 0;
    _back.enabled = t.offset < t.report.maxOffset;
    _latest.enabled = _next.enabled = t.offset > 0;
    _back.toolTip = t.monthly ? @"Previous month" : @"Previous week";
    _next.toolTip = t.monthly ? @"Following month" : @"Following week";
    _latest.toolTip = t.monthly ? @"Current month" : @"Current week";
    _exportButton.enabled = t.history.series.count > 0;
    _exportButton.toolTip = @"Export totals by model, day or hour";
    [_view update];
    _header.needsDisplay = _sidebar.needsDisplay = YES;
}
- (void)changePeriod:(NSButton *)b {
    TrendState *t = _view.trend;
    BOOL monthly = b == _trendMonth;
    if (t.monthly == monthly)
        return;
    Count hour = t.report.current.start;
    t.monthly = monthly;
    [t selectOffset:t.offset && hour ? MAX(0, periodOffset(_view.now, monthly, hour)) : 0];
}
- (void)chooseTrend:(NSMenuItem *)item {
    TrendState *t = _view.trend;
    if ([item.representedObject isKindOfClass:NSNumber.class]) {
        t.metric = (TrendMetric)item.tag;
        t.changed(NO);
    } else
        [t selectProvider:item.tag model:item.representedObject ?: @""];
}
- (void)showTrendMenu:(NSButton *)sender {
    TrendState *t = _view.trend;
    NSMenu *menu = [NSMenu new];
    void (^option)(NSString *, NSInteger, id, BOOL) = ^(NSString *title, NSInteger tag, id value, BOOL on) {
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(chooseTrend:) keyEquivalent:@""];
        item.target = self;
        item.tag = tag;
        item.representedObject = value;
        item.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    };
    if (sender == _trendMetric) {
        for (TrendMetric m = TotalVolume; m <= OutputVolume; m++)
            option(metricName(m), m, @(m), t.metric == m);
    } else if (sender == _trendSource) {
        option(@"All providers", AllSources, nil, t.filter == AllSources);
        for (int p = 0; p < SourceCount; p++)
            option(p == Gemini ? @"Gemini · Antigravity" : providerTitle(p), p, nil, t.filter == p);
    } else {
        option(@"All models", t.filter, @"", !t.model.length);
        for (HistorySeries *s in t.history.series) {
            if (t.filter != AllSources && s.source != t.filter)
                continue;
            NSString *title = t.filter == AllSources
                                  ? [NSString stringWithFormat:@"%@ · %@", providerTitle(s.source), s.model]
                                  : s.model;
            option(title, s.source, s.model, t.filter == s.source && [s.model isEqual:t.model]);
        }
    }
    [menu popUpMenuPositioningItem:nil
                        atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 3)
                            inView:sender];
}
- (void)layout {
#ifndef PREVIEW
    _view.now = time(NULL);
#endif
    BOOL trends = _view.mode == TrendsMode, scoring = _view.mode == IndexMode;
    _indexDaily.hidden = _indexHourly.hidden = !scoring;
    _indexRate.hidden = _indexScore.hidden = !scoring;
    if (scoring) {
        _indexRate.primary = _indexRate.state = !_view.scoreComparison;
        _indexScore.primary = _indexScore.state = _view.scoreComparison;
        _indexRate.needsDisplay = _indexScore.needsDisplay = YES;
        _indexDaily.primary = _indexDaily.state = !_view.scoreHourly;
        _indexHourly.primary = _indexHourly.state = _view.scoreHourly;
        _indexDaily.needsDisplay = _indexHourly.needsDisplay = YES;
        ScoreHistory *old = _view.scores;
        if (!old || old.five != _view.five || old.provider != _view.source || old.failed != _view.failed ||
            ![old.model isEqual:_model] || old.now / 3600 != _view.now / 3600 ||
            !sameClosedReports(old.inputs, _reports, _view.now)) {
            BOOL sameSource = old && _view.source == old.provider && _view.five == old.five;
            Count anchor = _anchorDay;
            BOOL pinned = _view.scoreOffset > 0 || (_view.scoreHourly && _view.scoreHour);
            if (!anchor && sameSource && pinned && _view.scoreOffset < (int)old.days.count)
                anchor = old.days[_view.scoreOffset].start;
            _anchorDay = 0;
            _view.scores =
                scoreHistory(_reports, _view.source, _view.five, _model, _view.now, _view.failed);
            if (anchor) {
                for (NSUInteger i = 0; i < _view.scores.days.count; ++i)
                    if (_view.scores.days[i].start == anchor) {
                        _view.scoreOffset = (int)i;
                        break;
                    }
            }
            _view.scoreOffset = MIN(_view.scoreOffset, MAX(0, (int)_view.scores.days.count - 1));
        } else
            old.inputs = _reports;
        if (_view.scoreHourly && _view.scoreHour) {
            BOOL found = NO;
            for (ScorePeriod *hour in [_view.scores hoursForDay:_view.scoreOffset])
                if (hour.start == _view.scoreHour)
                    found = YES;
            if (!found)
                _view.scoreHour = 0;
        }
    } else
        _view.scores = nil;
    for (Control *b in _trendControls)
        b.hidden = !trends;
    _view.account = _reports[@""];
    BOOL models = _view.mode == ModelsMode, resets = _view.mode == ResetMode,
         curve = _view.mode == CurveMode;
    _view.data = _reports ? ((resets || curve) ? _view.account : (_reports[_model] ?: NSData.data)) : nil;
    _view.snapshot = _summary;
    _picker.hidden = models || resets || curve || trends;
    _filter.hidden = _view.mode != RateMode;
    _filter.primary = _view.ratesOnly;
    _filter.image =
        [NSImage imageWithSystemSymbolName:_view.ratesOnly ? @"checkmark.square.fill" : @"square"
                  accessibilityDescription:nil];
    _filter.state = _view.ratesOnly ? NSControlStateValueOn : NSControlStateValueOff;
    _filter.needsDisplay = YES;
    _windowPicker.hidden = models || trends || _view.source == GeminiCLI;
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
        b.enabled = _view.source != GeminiCLI ||
                    (b.tag != RateMode && b.tag != ResetMode && b.tag != CurveMode && b.tag != IndexMode);
        b.needsDisplay = YES;
    }
    for (Control *b in _providers) {
        NSInteger selected = trends ? _view.trend.filter : _view.source;
        b.primary = !models && b.tag == (selected == GeminiCLI ? Gemini : selected);
        b.needsDisplay = YES;
    }
    if (trends) {
        _origin.hidden = _post.hidden = YES;
        [self layoutTrends];
        return;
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
    if (scoring) {
        _next.enabled = _view.scoreOffset > 0;
        _latest.enabled = _view.scoreOffset > 0 || (_view.scoreHourly && _view.scoreHour);
        _back.enabled = _view.scoreOffset + 1 < (int)_view.scores.days.count;
        _back.toolTip = @"Previous active day";
        _next.toolTip = @"Next active day";
        _latest.toolTip = _view.scoreHourly ? @"Latest completed active hour" : @"Latest active day";
        _exportButton.enabled = _view.scores.days.count > 0;
        _exportButton.toolTip = @"Export daily or hourly results, evidence or 1% intervals";
        _header.needsDisplay = _sidebar.needsDisplay = YES;
        return;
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
    if (button.tag != TrendsMode && _view.mode == TrendsMode) {
        [_historyJob cancel];
        _historyJob = nil;
        _view.trend.loading = NO;
        _view.trend.history = nil;
        _view.trend.report = nil;
    }
    _view.mode = button.tag;
    if (_view.mode == TrendsMode)
        [self loadHistory];
    [self layout];
    [_view scrollPoint:NSZeroPoint];
}
- (void)selectSource:(Provider)source model:(NSString *)model {
    if (![_model isEqual:model] || _view.source != source) {
        _view.scoreOffset = _view.activeOffset = 0;
        _view.scoreHour = 0;
    }
    _model = model;
    if (_view.source != source) {
        _view.source = source;
        _view.offset = _view.resetIndex = _view.activeOffset = 0;
        _view.cycleIndex = -1;
        _view.five = NO;
        _reports = nil;
        _view.steps = nil;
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
    if (_view.mode == TrendsMode) {
        [_view.trend selectProvider:b.tag model:@""];
        return;
    }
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
- (void)changeIndexMetric:(NSButton *)button {
    _view.scoreComparison = button == _indexScore;
    _view.scorePointer = NSZeroPoint;
    [self layout];
    [_view scrollPoint:NSZeroPoint];
}
- (void)changeIndexPeriod:(NSButton *)button {
    _view.scoreHourly = button == _indexHourly;
    _view.scorePointer = NSZeroPoint;
    [self layout];
    [_view scrollPoint:NSZeroPoint];
}
- (void)toggleWindow:(id)sender {
    _view.scoreHour = 0;
    _view.five = !_view.five;
    _view.scoreOffset = 0;
    _view.resetIndex = 0;
    _view.cycleIndex = -1;
    [_view scrollPoint:NSZeroPoint];
    _reports = nil;
    _view.steps = nil;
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
    if (source == Codex)
        _codexScanHour = time(NULL) / 3600;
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
    if (_view.mode == TrendsMode) {
        [_view.trend selectOffset:b.tag ? MAX(0, _view.trend.offset + (int)b.tag) : 0];
        return;
    }
    if (_view.mode == IndexMode) {
        _view.scoreHour = 0;
        _view.scorePointer = NSZeroPoint;
        _view.scoreOffset = b.tag ? MAX(0, _view.scoreOffset + (int)b.tag) : 0;
    } else if (_view.mode == CurveMode)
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
- (void)showExportMenu:(NSMenu *)menu {
    [menu popUpMenuPositioningItem:nil
                        atLocation:NSMakePoint(0, NSHeight(_exportButton.bounds) + 3)
                            inView:_exportButton];
}
- (void)save:(id)sender {
    if (!_exportButton.enabled)
        return;
    BOOL curve = _view.mode == CurveMode, trends = _view.mode == TrendsMode;
    BOOL scoring = _view.mode == IndexMode;
    // The toolbar button and the main menu command (Cmd-S) both start here.
    if (curve || trends || scoring) {
        NSMenu *menu = [NSMenu new];
        NSArray *options =
            scoring  ? @[ @"Daily index", @"Hourly index", @"Hourly evidence", @"1% intervals" ]
            : trends ? @[ @"Provider and model totals", @"Daily comparison", @"Hourly comparison" ]
                     : @[ @"Usage bands", @"Observed 1 pp intervals", @"Hourly evidence" ];
        for (NSString *name in options) {
            NSMenuItem *item =
                [menu addItemWithTitle:name action:@selector(saveChoice:) keyEquivalent:@""];
            item.target = self;
            item.tag = menu.numberOfItems;
            if ((curve && item.tag == 2 && !hasWholeSteps(_view.steps)) ||
                (scoring && item.tag == 4 && ![self canExportIntervals]))
                item.action = NULL;
        }
        [self showExportMenu:menu];
        return;
    }
    [self writeExport:1];
}
- (BOOL)canExportIntervals {
    return _view.mode == IndexMode && !_model.length && !_view.failed &&
           stepRange(_view.steps, 0, _view.now / 3600).length > 0;
}
- (void)saveChoice:(NSMenuItem *)item {
    if (_exportButton.enabled && item.tag >= 1 && item.tag <= ([self canExportIntervals] ? 4 : 3))
        [self writeExport:item.tag];
}
- (void)writeExport:(NSInteger)choice {
    NSSavePanel *p = [NSSavePanel savePanel];
    BOOL models = _view.mode == ModelsMode, resets = _view.mode == ResetMode,
         curve = _view.mode == CurveMode;
    BOOL trends = _view.mode == TrendsMode, scoring = _view.mode == IndexMode;
    BOOL steps = curve && choice == 2, evidence = curve && choice == 3;
    TrendDetail detail = trends ? (TrendDetail)(choice - 1) : PeriodDetail;
    BOOL intervals = scoring && choice == 4;
    ScoreExport format = scoring && !intervals ? (ScoreExport)(choice - 1) : DailyScores;
    NSString *contents = intervals  ? intervalCSV(_view.steps, _view.now)
                         : scoring  ? scoreCSV(_view.scores, format)
                         : trends   ? trendCSV(_view.trend.report, detail)
                         : evidence ? csv(_view.account, _view.five)
                         : steps    ? stepCSV(_view.steps)
                         : curve    ? curveCSV(_view.cycles)
                         : models   ? t3CSV(_view.snapshot)
                         : resets   ? resetCSV(_view.account, _view.now)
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
    if (scoring)
        p.nameFieldStringValue =
            [NSString stringWithFormat:@"%@-%@-index%@.csv", providerName(_view.source),
                                       _view.five ? @"5h" : @"weekly",
                                       @[ @"", @"-hourly", @"-evidence", @"-steps" ][choice - 1]];
    if (trends)
        p.nameFieldStringValue =
            [NSString stringWithFormat:@"usage-%@-%@-%@.csv", _view.trend.monthly ? @"month" : @"week",
                                       stamp(_view.trend.report.current.start * 3600, @"yyyy-MM-dd"),
                                       @[ @"models", @"days", @"hours" ][detail]];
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
    _sidebar.logo = [NSImage imageNamed:@"TrackerLogo"];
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
          action:@selector(refreshAction)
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
    _view.trend = [TrendState new];
    _view.trend.changed = ^(BOOL scroll) {
        Controller *controller = weakController;
        controller.view.trend.report = nil;
        controller.view.trend.pointer = NSZeroPoint;
        [controller layout];
        if (scroll)
            [controller.view scrollPoint:NSZeroPoint];
    };
    _trendSource = [self button:@""
                         symbol:@"square.stack.3d.up"
                            tip:@"Filter by provider"
                           rect:NSMakeRect(335, 21, 170, 37)
                           kind:ModelButton
                         action:@selector(showTrendMenu:)
                            tag:0];
    _trendModel = [self button:@""
                        symbol:@"cube"
                           tip:@"Filter by model"
                          rect:NSMakeRect(511, 21, 224, 37)
                          kind:ModelButton
                        action:@selector(showTrendMenu:)
                           tag:0];
    _trendWeek = [self button:@"Weekly"
                       symbol:nil
                          tip:@"Weeks starting Monday"
                         rect:NSMakeRect(530, 79, 74, 37)
                         kind:FilterButton
                       action:@selector(changePeriod:)
                          tag:0];
    _trendMonth = [self button:@"Monthly"
                        symbol:nil
                           tip:@"Calendar months"
                          rect:NSMakeRect(609, 79, 81, 37)
                          kind:FilterButton
                        action:@selector(changePeriod:)
                           tag:1];
    _trendMetric = [self button:@""
                         symbol:@"slider.horizontal.3"
                            tip:@"Select token component"
                           rect:NSMakeRect(696, 79, 222, 37)
                           kind:ModelButton
                         action:@selector(showTrendMenu:)
                            tag:0];
    _trendControls = @[ _trendWeek, _trendMonth, _trendMetric, _trendSource, _trendModel ];
    _indexRate = [self button:@"Tokens per 1%"
                       symbol:nil
                          tip:@"Total tokens per percentage point of measured quota usage"
                         rect:NSMakeRect(351, 21, 126, 37)
                         kind:FilterButton
                       action:@selector(changeIndexMetric:)
                          tag:0];
    _indexScore = [self button:@"BS score"
                        symbol:nil
                           tip:@"Compare quota usage with similar past work"
                          rect:NSMakeRect(482, 21, 83, 37)
                          kind:FilterButton
                        action:@selector(changeIndexMetric:)
                           tag:1];
    _indexDaily = [self button:@"Daily"
                        symbol:nil
                           tip:@"Daily index"
                          rect:NSMakeRect(585, 21, 70, 37)
                          kind:FilterButton
                        action:@selector(changeIndexPeriod:)
                           tag:0];
    _indexHourly = [self button:@"Hourly"
                         symbol:nil
                            tip:@"Hourly index for the selected day"
                           rect:NSMakeRect(660, 21, 75, 37)
                           kind:FilterButton
                         action:@selector(changeIndexPeriod:)
                            tag:1];
    _view.selectScore = ^(int offset, NSString *model) {
        Controller *controller = weakController;
        if (model != nil && controller.view.scores.days.count) {
            controller.anchorDay = controller.view.scores.days[offset].start;
            controller.model = model;
        }
        if (offset != controller.view.scoreOffset)
            controller.view.scoreHour = 0;
        controller.view.scorePointer = NSZeroPoint;
        controller.view.scoreOffset = offset;
        [controller layout];
        [controller.view scrollPoint:NSZeroPoint];
    };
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
                             rect:NSMakeRect(13, 440 + 42 * i, SidebarWidth - 26, 40)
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
    NSArray *titles = @[
        @"Overview", @"Tokens / 1 pp", @"T3 models", @"Reset history", @"Quota analysis", @"Usage trends",
        @"Bullshit Index"
    ];
    NSArray *icons = @[
        @"square.grid.2x2", @"chart.bar", @"square.stack.3d.up", @"clock.arrow.circlepath",
        @"chart.xyaxis.line", @"chart.bar.xaxis", @"gauge"
    ];
    for (int i = 0; i < 7; i++) {
        int row = (int[]){0, 3, 6, 5, 4, 2, 1}[i];
        Control *tab = [self button:titles[i]
                             symbol:icons[i]
                                tip:titles[i]
                               rect:NSMakeRect(13, 104 + 40 * row, SidebarWidth - 26, 38)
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
    _window.contentMinSize = NSMakeSize(Width + RailWidth, 580);
    _window.contentMaxSize =
        NSMakeSize(Width + SidebarWidth, HeaderHeight + TableY + 24 * RowHeight + 82 - BodyTop);
    NSRect frame = _window.frame;
    frame.size.width = width;
    NSRect visible = _window.screen.visibleFrame;
    if (NSWidth(visible) > 0)
        frame.origin.x = MAX(NSMinX(visible), MIN(NSMaxX(visible) - width, NSMinX(frame)));
    [_window setFrame:frame display:YES];
    _window.contentMinSize = NSMakeSize(width, 580);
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
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"ShowIndex"])
        _view.mode = IndexMode;
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"ShowTrends"]) {
        _view.mode = TrendsMode;
        [self loadHistory];
    }
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    CGFloat height = MIN(816, NSHeight(screen) - 32);
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults objectForKey:@"CompactSidebar"]) {
        NSNumber *previous = [defaults persistentDomainForName:@"io.github.token-bullshit-detector"][@"CompactSidebar"];
        if (previous)
            [defaults setBool:previous.boolValue forKey:@"CompactSidebar"];
    }
    _compact = [defaults boolForKey:@"CompactSidebar"] ||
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
                                          if (self.view.mode == TrendsMode &&
                                              self.view.trend.readHour != time(NULL) / 3600)
                                              [self loadHistory];
                                          if (self.view.source == Codex &&
                                              self.codexScanHour != time(NULL) / 3600)
                                              [self refresh];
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
        [menu addItemWithTitle:@"Refresh" action:@selector(refreshAction) keyEquivalent:@"r"].target =
            controller;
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
