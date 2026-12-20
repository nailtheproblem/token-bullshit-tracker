#import "CodexResets.h"
#import "Curve.h"
#include <sys/stat.h>
#include <unistd.h>

static NSString *model = @"";
static Provider source;
static BOOL five, listModels, resets, curve, steps;
static int report(BOOL watch) {
    @autoreleasepool {
        double start = NSProcessInfo.processInfo.systemUptime;
        ScanStats stats = {0};
        NSData *points = nil;
        Reports *reports = scan(source, five, &stats, steps ? &points : NULL);
        if (watch && source == Codex)
            monitorCodexCredits(stats, ^{
                report(YES);
            });
        if (stats.quotaError)
            fprintf(stderr, "Gemini quota unavailable. Check agy usage --json.\n");
        if (listModels) {
            for (NSString *name in [reports.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
                if (name.length)
                    puts(name.UTF8String);
            }
            return stats.errors ? 1 : 0;
        }
        NSData *d = reports[model];
        if (!d && !watch) {
            fprintf(stderr, "Model unavailable. Use --models to list recorded models.\n");
            return 2;
        }
        if (curve || steps) {
            printf("%s", (steps ? stepCSV(points) : curveCSV(quotaCurves(d, time(NULL)))).UTF8String);
            return stats.errors ? 1 : 0;
        }
        if (resets) {
            printf("%s", resetCSV(d, time(NULL)).UTF8String);
            return stats.errors ? 1 : 0;
        }
        if (watch) {
            static NSData *previous;
            if (previous && [previous isEqualToData:d] && !stats.errors)
                return 0;
            previous = d;
            if (isatty(STDOUT_FILENO))
                printf("\033[2J\033[H");
            printf("Token usage shitting detector    %s KST\n\n",
                   stamp(time(NULL), @"MMM d HH:mm:ss").UTF8String);
            printf("%s  /  %s\n", providerName(source).UTF8String,
                   model.length ? model.UTF8String : "All models");
            Reading reading = five ? stats.shortTerm : stats.weekly;
            if (reading.seen)
                printf("%s quota  %.2f%% used    Sampled %s KST\n", five ? "5-hour" : "Weekly",
                       reading.used, stamp(reading.seen, @"MMM dd HH:mm").UTF8String);
            printf("Hour (KST)        Total tokens        Matched   Cached input       Output   Quota used "
                   "    Delta    "
                   "pp / 1M   Tokens / 1 pp    3h pooled\n");
            const Hour *a = d.bytes;
            int n = (int)(d.length / sizeof(Hour));
            if (!n)
                puts("No usage samples for this selection.");
            for (int i = MAX(n - 12, 0); i < n; i++) {
                Hour r = a[i];
                NSString *used =
                    r.first < 0 ? @"-" : [NSString stringWithFormat:@"%g -> %g%%", r.first, r.last];
                printf("%s  %14lld %14lld %14lld %12lld %13s ",
                       stamp(r.hour * 3600, @"MMM dd HH:mm").UTF8String, r.total, matched(r), r.cached,
                       r.output, used.UTF8String);
                if (valid(r)) {
                    printf("%5g pp", r.last - r.first);
                    if (matched(r))
                        printf("  %8.4f", (r.last - r.first) * 1e6 / matched(r));
                    else
                        printf("         -");
                } else
                    printf("       -         -");
                double rate = perPoint(r), rolling = rollingRate(a, i);
                if (isfinite(rate))
                    printf(" %14lld", llround(rate));
                else
                    printf("              -");
                if (isfinite(rolling))
                    printf(" %12lld", llround(rolling));
                else
                    printf("            -");
                if (r.flags & Mixed)
                    printf("  mixed");
                if (r.flags & Reset)
                    printf("  reset");
                if (r.flags & Gap)
                    printf("  gap");
                if (r.flags & Partial)
                    printf("  partial");
                if (r.flags & Reversal)
                    printf("  dip");
                puts("");
            }
            fflush(stdout);
        } else
            printf("%s", csv(d, five).UTF8String);
        fprintf(stderr, "%d files, %lld log bytes read, %d errors, %.2f ms\n", stats.files, stats.bytes,
                stats.errors, (NSProcessInfo.processInfo.systemUptime - start) * 1000);
        return stats.errors ? 1 : 0;
    }
}
int main(int argc, char **argv) {
    @autoreleasepool {
        umask(0077);
        if (argc == 2 && !strcmp(argv[1], "--sync-announcements"))
            return syncAnnouncements() ? 0 : 1;
        if (argc == 2 && !strcmp(argv[1], "--sync-resets")) {
            if (syncCodexCredits())
                return 0;
            fprintf(stderr, "Codex reset credit data unavailable. Check the signed-in Codex CLI.\n");
            return 1;
        }
        BOOL watch = NO, t3 = NO;
        for (int i = 1; i < argc; i++) {
            if (!strcmp(argv[i], "--watch"))
                watch = YES;
            else if (!strcmp(argv[i], "--csv"))
                continue;
            else if (!strcmp(argv[i], "--models"))
                listModels = YES;
            else if (!strcmp(argv[i], "--claude"))
                source = Claude;
            else if (!strcmp(argv[i], "--gemini"))
                source = Gemini;
            else if (!strcmp(argv[i], "--gemini-cli"))
                source = GeminiCLI;
            else if (!strcmp(argv[i], "--5h"))
                five = YES;
            else if (!strcmp(argv[i], "--steps"))
                steps = YES;
            else if (!strcmp(argv[i], "--curve"))
                curve = YES;
            else if (!strcmp(argv[i], "--resets"))
                resets = YES;
            else if (!strcmp(argv[i], "--t3"))
                t3 = YES;
            else if (!strcmp(argv[i], "--model") && i + 1 < argc)
                model = [NSString stringWithUTF8String:argv[++i]];
            else {
                puts("Usage: tusd [--claude | --gemini | --gemini-cli] [--5h] [--resets | --curve | "
                     "--steps] "
                     "[--models | "
                     "--model NAME] [--csv | --watch]\n"
                     "       tusd --sync-announcements    Update public Codex reset dates\n"
                     "       tusd --sync-resets    Read the current Codex reset balance\n"
                     "       tusd --t3    Export daily T3 Code model totals from its local snapshot");
                return strcmp(argv[i], "--help") ? 2 : 0;
            }
        }
        if (t3) {
            if (watch || source || five || resets || curve || steps || listModels || model.length)
                return 2;
            NSDictionary *summary = t3Summary();
            if (!summary.count) {
                fprintf(stderr, "No supported T3 Code summary found.\n");
                return 1;
            }
            printf("%s", t3CSV(summary).UTF8String);
            return 0;
        }
        if (source == GeminiCLI && (five || resets || curve || steps))
            return 2;
        if (resets + curve + steps > 1 ||
            ((resets || curve || steps) && (watch || listModels || model.length)))
            return 2;
        if (!watch || listModels)
            return report(NO);
        setWatchSource(source);
        startWatching(^{
            report(YES);
        });
        report(YES);
        CFRunLoopRun();
        return 0;
    }
}
