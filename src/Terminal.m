#import "Terminal.h"
#include <signal.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

static struct termios original;
static BOOL active, colour;
static NSMutableArray *sources;
static NSArray<TerminalLine *> *lastFrame;
static TerminalView *view;

static void writeScreen(const char *p, size_t n) {
    while (n) {
        ssize_t written = write(STDOUT_FILENO, p, n);
        if (written < 0 && errno == EINTR)
            continue;
        if (written <= 0)
            break;
        n -= written;
        p += written;
    }
}
static void restore(void) {
    if (!active)
        return;
    active = NO;
    const char *s = "\033[0m\033[?2004l\033[?25h\033[?1049l";
    writeScreen(s, strlen(s));
    while (tcsetattr(STDIN_FILENO, TCSANOW, &original) < 0 && errno == EINTR) {
    }
}
static BOOL enter(void) {
    struct termios mode = original;
    mode.c_lflag &= ~(ICANON | ECHO | IEXTEN | ISIG);
    mode.c_iflag &= ~(IXON | ICRNL);
    mode.c_cc[VMIN] = 1;
    mode.c_cc[VTIME] = 0;
    if (tcsetattr(STDIN_FILENO, TCSANOW, &mode) < 0)
        return NO;
    active = YES;
    const char *s = "\033[?1049h\033[?25l\033[?2004h";
    writeScreen(s, strlen(s));
    return YES;
}
static void render(BOOL redraw) {
    if (!active)
        return;
    struct winsize size = {0};
    ioctl(STDOUT_FILENO, TIOCGWINSZ, &size);
    // Reserve the rightmost column to avoid auto-wrap. Bound allocations even
    // when a remote PTY reports nonsensical dimensions.
    int width = MIN(240, size.ws_col ? MAX(1, (int)size.ws_col - 1) : 79);
    int height = MIN(120, size.ws_row ?: 24);
    NSArray<TerminalLine *> *frame = [view linesForWidth:width height:height now:time(NULL)];
    NSMutableString *out = [NSMutableString string];
    if (redraw || frame.count != lastFrame.count) {
        lastFrame = nil;
        [out appendString:@"\033[2J"];
    }
    const char *tones[] = {"", "\033[1;36m", "\033[36m", "\033[1;7m", "\033[2m", "\033[1;33m"};
    for (NSUInteger i = 0; i < frame.count; i++) {
        TerminalLine *row = frame[i], *old = lastFrame[i];
        if (old && old.tone == row.tone && [old.text isEqual:row.text])
            continue;
        if (!old && !row.text.length)
            continue;
        const char *tone = colour ? tones[row.tone] : "";
        [out appendFormat:@"\033[%lu;1H\033[K%s%@%s", (unsigned long)i + 1, tone, row.text,
                          *tone ? "\033[0m" : ""];
    }
    lastFrame = frame;
    if (out.length)
        writeScreen(out.UTF8String, [out lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
}

typedef NS_ENUM(int, DataKind) { Live, Calendar, Snapshot };
static DataKind kind(void) {
    return view.page == T3Page ? Snapshot : view.page == TrendsPage ? Calendar : Live;
}
static BOOL dirty[3] = {YES, YES, YES}, busy;
static NSProgress *job;
static void load(void) {
    if (busy || !dirty[kind()])
        return;
    busy = YES;
    DataKind target = kind();
    dirty[target] = NO;
    Provider provider = view.provider;
    BOOL five = view.five;
    view.loading = YES;
    NSProgress *task = job = [NSProgress progressWithTotalUnitCount:1];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            ScanStats stats = {0};
            NSData *steps = nil;
            Reports *reports = target == Live ? scanLocal(provider, five, &stats, &steps) : nil;
            History *history = target == Calendar ? readHistory(
                                                        provider,
                                                        ^BOOL {
                                                            return task.cancelled;
                                                        },
                                                        nil)
                                                  : nil;
            NSDictionary *summary = target == Snapshot ? t3Summary() : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                @autoreleasepool {
                    busy = NO;
                    view.loading = NO;
                    job = nil;
                    if (!task.cancelled) {
                        if (target == Live) {
                            view.reports = reports;
                            view.steps = steps;
                            view.stats = stats;
                        } else if (target == Calendar)
                            view.history = history;
                        else
                            view.summary = summary;
                    }
                    load();
                    render(NO);
                }
            });
        }
    });
}
// A single in-flight scan and a dirty bit per dataset coalesce bursts. Do not
// discard an append that arrives between the scan's stat and its last read.
static void invalidate(void) {
    dirty[Live] = dirty[Calendar] = dirty[Snapshot] = YES;
    load();
}
static void changePage(TerminalPage page) {
    DataKind old = kind();
    view.showSteps = NO;
    view.page = page;
    view.selected = 0;
    view.offset = 0;
    view.help = NO;
    if (busy && old != kind()) {
        dirty[old] = YES;
        [job cancel];
    }
    load();
}
static void provider(int direction) {
    [job cancel];
    view.showSteps = NO;
    view.provider = (view.provider + SourceCount + direction) % SourceCount;
    if (view.provider == GeminiCLI)
        view.five = NO;
    view.model = @"";
    view.history = nil;
    view.reports = nil;
    view.selected = view.offset = 0;
    if (view.page == T3Page)
        view.page = HoursPage;
    setWatchSource(view.provider);
    invalidate();
}
static void suspend(void) {
    restore();
    kill(getpid(), SIGSTOP);
}
static void key(int ch) {
    if (ch == 'q' || ch == 3 || ch == 4)
        exit(ch == 3 ? 130 : 0);
    if (ch == 26) {
        suspend();
        return;
    }
    if (ch == '?') {
        view.help = !view.help;
        return;
    }
    if (view.help) {
        if (ch == 27 || ch == '\r')
            view.help = NO;
        return;
    }
    if (ch >= '1' && ch <= '6') {
        changePage(ch - '1');
        return;
    }
    if (view.page == IndexPage && view.provider != GeminiCLI) {
        if (ch == 's' || (view.showSteps && (ch == '\r' || ch == 27))) {
            view.showSteps = !view.showSteps;
            view.stepOffset = 0;
            return;
        }
        if (ch == 'b') {
            view.showSteps = NO;
            view.compareScores = !view.compareScores;
            return;
        }
        if (view.showSteps) {
            switch (ch) {
            case 'g':
                view.stepOffset = 0;
                return;
            case 'G':
                view.stepOffset = INT_MAX / 2;
                return;
            case 'j':
                view.stepOffset++;
                return;
            case 'k':
                view.stepOffset = MAX(0, view.stepOffset - 1);
                return;
            case 'h':
                view.stepOffset += view.pageSize;
                return;
            case 'l':
                view.stepOffset = MAX(0, view.stepOffset - view.pageSize);
                return;
            case 'd':
            case 'm':
            case 'M':
            case 'w':
                view.showSteps = NO;
                break;
            }
        }
    }
    switch (ch) {
    case '\t':
        provider(1);
        break;
    case 'P':
        provider(-1);
        break;
    case 'r':
        if (view.provider == Codex)
            refreshCodexSpeeds();
        invalidate();
        break;
    case 'g':
        view.selected = view.offset = 0;
        break;
    case 'G':
        view.selected = MAX(0, view.count - 1);
        break;
    case 'j':
        view.selected = MIN(view.selected + 1, MAX(0, view.count - 1));
        break;
    case 'k':
        view.selected = MAX(0, view.selected - 1);
        break;
    case 'h':
    case 'l': {
        int step = ch == 'h' ? 1 : -1;
        if (view.page == TrendsPage || (view.page == IndexPage && view.hourlyIndex)) {
            view.offset = MAX(0, view.offset + step);
            view.selected = 0;
        } else
            view.selected = MAX(0, MIN(view.count - 1, view.selected + step * view.pageSize));
        break;
    }
    case 'd':
        if (view.page == IndexPage && view.provider != GeminiCLI) {
            // In hourly mode offset is the active day, selected is the hour within it.
            view.hourlyIndex = !view.hourlyIndex;
            if (view.hourlyIndex) {
                view.offset = view.selected;
                view.selected = 0;
            } else {
                view.selected = view.offset;
                view.offset = 0;
            }
        } else if (view.page == TrendsPage) {
            view.monthly = !view.monthly;
            view.selected = view.offset = 0;
        }
        break;
    case 't':
        if (view.page == TrendsPage)
            view.metric = (view.metric + 1) % (OutputVolume + 1);
        break;
    case 'w':
        if (view.provider != GeminiCLI && kind() == Live) {
            [job cancel];
            view.five = !view.five;
            view.selected = view.offset = 0;
            view.reports = nil;
            dirty[Live] = YES;
            load();
        }
        break;
    case 'm':
    case 'M': {
        if (view.page == T3Page || view.page == ResetsPage)
            break;
        NSArray *models = view.models;
        if (view.page == TrendsPage && view.history) {
            NSMutableArray *historical = [NSMutableArray arrayWithObject:@""];
            for (HistorySeries *item in view.history.series)
                [historical addObject:item.model];
            models = historical;
        }
        NSUInteger i = [models indexOfObject:view.model];
        view.model =
            i == NSNotFound ? @"" : models[(i + (ch == 'm' ? 1 : models.count - 1)) % models.count];
        view.selected = 0;
        if (view.page == IndexPage)
            view.offset = 0;
        if (view.page == ModelsPage)
            changePage(HoursPage);
        break;
    }
    case '\r':
    case '\n':
        if (view.page == ModelsPage && (NSUInteger)view.selected < view.models.count) {
            view.model = view.models[view.selected];
            changePage(HoursPage);
        }
        break;
    }
}
// Reads can split a CSI sequence, or contain many keys. Ignore bracketed
// paste (including embedded shortcuts) instead of replaying it as commands.
static void input(unsigned char ch) {
    static char sequence[32];
    static unsigned used;
    static BOOL paste;
    if (ch == 27) {
        used = 1;
        return;
    }
    if (!used) {
        if (!paste)
            key(ch);
        return;
    }
    if (used == 1 && ch != '[' && ch != 'O') {
        used = 0;
        if (!paste) {
            key(27);
            key(ch);
        }
        return;
    }
    if (used < sizeof sequence - 1)
        sequence[used++] = ch;
    if (used <= 2 || ch < 0x40 || ch > 0x7e)
        return;
    sequence[used] = 0;
    used = 0;
    if (!strcmp(sequence + 1, "[200~"))
        paste = YES;
    else if (!strcmp(sequence + 1, "[201~"))
        paste = NO;
    else if (!paste) {
        switch (ch) {
        case 'A':
            key('k');
            break;
        case 'B':
            key('j');
            break;
        case 'C':
            key('l');
            break;
        case 'D':
            key('h');
            break;
        case 'H':
            key('g');
            break;
        case 'F':
            key('G');
            break;
        case 'Z':
            key('P');
            break;
        case '~':
            if (!strcmp(sequence + 1, "[5~"))
                key('l');
            if (!strcmp(sequence + 1, "[6~"))
                key('h');
        }
    }
}
static dispatch_source_t observe(dispatch_source_type_t type, uintptr_t id, dispatch_block_t block) {
    dispatch_source_t src = dispatch_source_create(type, id, 0, dispatch_get_main_queue());
    if (!src)
        exit(1);
    [sources addObject:src];
    dispatch_source_set_event_handler(src, ^{
        @autoreleasepool {
            block();
        }
    });
    return src;
}
int runTerminal(Provider p, BOOL five, NSString *model) {
    const char *term = getenv("TERM");
    if (!isatty(STDIN_FILENO) || !isatty(STDOUT_FILENO) || (term && !strcmp(term, "dumb")) ||
        tcgetattr(STDIN_FILENO, &original) < 0) {
        fputs("The TUI needs an interactive terminal. Use --csv or --watch for pipes.\n", stderr);
        return 2;
    }
    atexit(restore);
    sources = [NSMutableArray array];
    colour = !getenv("NO_COLOR");
    view = [TerminalView new];
    view.provider = p;
    view.five = five;
    view.model = model;
    int signals[] = {SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGPIPE, SIGTSTP, SIGCONT, SIGWINCH};
    for (size_t i = 0; i < sizeof signals / sizeof *signals; i++) {
        int s = signals[i];
        signal(s, SIG_IGN);
        dispatch_resume(observe(DISPATCH_SOURCE_TYPE_SIGNAL, s, ^{
            if (s == SIGTSTP)
                suspend();
            else if (s == SIGCONT) {
                if (!active && !enter())
                    exit(1);
                render(YES);
            } else if (s == SIGWINCH)
                render(YES);
            else
                exit(128 + s);
        }));
    }
    if (!enter()) {
        perror("Cannot configure terminal");
        return 1;
    }
    dispatch_resume(observe(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, ^{
        unsigned char buf[256];
        ssize_t n = read(STDIN_FILENO, buf, sizeof buf);
        if (n < 0 && (errno == EINTR || errno == EAGAIN))
            return;
        if (n <= 0)
            exit(0);
        for (ssize_t i = 0; i < n; i++)
            input(buf[i]);
        render(NO);
    }));
    dispatch_source_t clock = observe(DISPATCH_SOURCE_TYPE_TIMER, 0, ^{
        dirty[Calendar] = YES;
        if (view.provider == Claude || view.provider == Codex)
            dirty[Live] = YES;
        load();
        render(NO);
    });
    struct timespec next = {.tv_sec = (time(NULL) / 3600 + 1) * 3600};
    dispatch_source_set_timer(clock, dispatch_walltime(&next, 0), 3600 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_resume(clock);
    render(YES);
    setWatchSource(p);
    startWatching(^{
        // Trends only include closed hours. Defer re-indexing during a
        // streaming response until entry, a manual refresh or hour rollover.
        dirty[Live] = dirty[Calendar] = dirty[Snapshot] = YES;
        if (kind() != Calendar)
            load();
    });
    load();
    CFRunLoopRun();
    return 0;
}
