#import "Usage.h"
#include <sys/stat.h>
#include <unistd.h>

static NSString *model = @"";
static BOOL claude, listModels;
static int report(BOOL watch) {
    @autoreleasepool {
        double start = NSProcessInfo.processInfo.systemUptime;
        ScanStats stats = {0};
        Reports *reports = scan(claude, &stats);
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
        if (watch) {
            static NSData *previous;
            if (previous && [previous isEqualToData:d] && !stats.errors)
                return 0;
            previous = d;
            if (isatty(STDOUT_FILENO))
                printf("\033[2J\033[H");
            printf("Token usage shitting detector    %s KST\n\n",
                   stamp(time(NULL), @"MMM d HH:mm:ss").UTF8String);
            printf("%s  /  %s\n", claude ? "Claude Code" : "Codex",
                   model.length ? model.UTF8String : "All models");
            printf("Hour (KST)        Total tokens   Cached input       Output   Weekly used    Delta    "
                   "pp / 1M   Tokens / 1 pp    3h pooled\n");
            const Hour *a = d.bytes;
            int n = (int)(d.length / sizeof(Hour));
            if (!n)
                puts("No usage samples for this selection.");
            for (int i = MAX(n - 12, 0); i < n; i++) {
                Hour r = a[i];
                NSString *used =
                    r.first < 0 ? @"-" : [NSString stringWithFormat:@"%g -> %g%%", r.first, r.last];
                printf("%s  %14lld %14lld %12lld %13s ", stamp(r.hour * 3600, @"MMM dd HH:mm").UTF8String,
                       r.total, r.cached, r.output, used.UTF8String);
                if (valid(r)) {
                    printf("%5g pp", r.last - r.first);
                    if (r.total)
                        printf("  %8.4f", (r.last - r.first) * 1e6 / r.total);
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
            printf("%s", csv(d).UTF8String);
        fprintf(stderr, "%d files, %lld log bytes read, %d errors, %.2f ms\n", stats.files, stats.bytes,
                stats.errors, (NSProcessInfo.processInfo.systemUptime - start) * 1000);
        return stats.errors ? 1 : 0;
    }
}
int main(int argc, char **argv) {
    @autoreleasepool {
        umask(0077);
        BOOL watch = NO, t3 = NO;
        for (int i = 1; i < argc; i++) {
            if (!strcmp(argv[i], "--watch"))
                watch = YES;
            else if (!strcmp(argv[i], "--csv"))
                continue;
            else if (!strcmp(argv[i], "--models"))
                listModels = YES;
            else if (!strcmp(argv[i], "--claude"))
                claude = YES;
            else if (!strcmp(argv[i], "--t3"))
                t3 = YES;
            else if (!strcmp(argv[i], "--model") && i + 1 < argc)
                model = [NSString stringWithUTF8String:argv[++i]];
            else {
                puts("Usage: tusd [--claude] [--models | --model NAME] [--csv | --watch]\n"
                     "       tusd --t3    Export daily T3 Code model totals from its local snapshot");
                return strcmp(argv[i], "--help") ? 2 : 0;
            }
        }
        if (t3) {
            if (watch || claude || listModels || model.length)
                return 2;
            NSDictionary *summary = t3Summary();
            if (!summary.count) {
                fprintf(stderr, "No supported T3 Code summary found.\n");
                return 1;
            }
            printf("%s", t3CSV(summary).UTF8String);
            return 0;
        }
        if (!watch || listModels)
            return report(NO);
        setWatchSource(claude);
        startWatching(^{
            report(YES);
        });
        report(YES);
        CFRunLoopRun();
        return 0;
    }
}
