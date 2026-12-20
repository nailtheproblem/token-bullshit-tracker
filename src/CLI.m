#import "Usage.h"
#include <sys/stat.h>
#include <unistd.h>

static int report(BOOL watch) {
    @autoreleasepool {
        double start = NSProcessInfo.processInfo.systemUptime;
        ScanStats stats = {0};
        NSData *d = scan(codexHome(), cachePath(), &stats);
        if (watch) {
            static NSData *previous;
            if (previous && [previous isEqualToData:d] && !stats.errors)
                return 0;
            previous = d;
            if (isatty(STDOUT_FILENO))
                printf("\033[2J\033[H");
            printf("Token usage shitting detector    %s KST\n\n",
                   stamp(time(NULL), @"MMM d HH:mm:ss").UTF8String);
            printf("Hour (KST)        Total tokens   Cached input       Output   Weekly used    Delta    "
                   "pp / 1M\n");
            const Hour *a = d.bytes;
            int n = (int)(d.length / sizeof(Hour));
            if (!n)
                puts("No Codex usage samples found.");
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
                } else
                    printf("       -");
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
        if (argc == 1 || !strcmp(argv[1], "--csv"))
            return report(NO);
        if (!strcmp(argv[1], "--watch")) {
            startWatching(^{
                report(YES);
            });
            report(YES);
            CFRunLoopRun();
            return 0;
        }
        puts("Usage: tusd [--csv | --watch]\n  --csv    Print hourly records (default)\n  --watch  Follow "
             "the latest 12 active hours until Ctrl-C");
        return strcmp(argv[1], "--help") ? 2 : 0;
    }
}
