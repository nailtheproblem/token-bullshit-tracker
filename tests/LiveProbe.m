// Drive the real long-lived scanner in a synthetic home, one snapshot per
// command. Keep the previous snapshot alive as the app would during refresh.
#import "../src/BullshitIndex.h"
#import "../src/Curve.h"
#include <sys/resource.h>
#include <sys/stat.h>
#include <time.h>

static NSArray *reading(Reading r) {
    return @[ @(r.seen), @(r.reset), @(r.used) ];
}

int main(void) {
    @autoreleasepool {
        NSDictionary *env = NSProcessInfo.processInfo.environment;
        NSString *root = env[@"TBT_TEST_ROOT"];
        if (!root.length || ![root isEqual:env[@"CODEX_HOME"]] ||
            ![[root stringByAppendingPathComponent:@"cache"] isEqual:env[@"TBT_CACHE"]] ||
            ![env[@"TBT_SPEED_METADATA"] isEqual:@"off"] || ![env[@"TBT_RESET_FEED"] isEqual:@"off"] ||
            ![env[@"TBT_CODEX"] isEqual:@"off"])
            return 2;
        umask(0077);
        Reports *previous = nil;
        NSData *oldSteps = nil;
        int cmd;
        while ((cmd = getchar()) != EOF) {
            if (cmd == '\n')
                continue;
            @autoreleasepool {
                BOOL five = cmd == 's' || cmd == 'S', quick = cmd == 'b';
                if (cmd == 'S' || cmd == 'W')
                    refreshCodexSpeeds();
                ScanStats stats;
                NSData *steps;
                uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                Reports *reports = scanLocal(Codex, five, &stats, &steps);
                uint64_t ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
                struct rusage ru = {0};
                getrusage(RUSAGE_SELF, &ru);
                NSData *rows = reports[@""];
                NSUInteger count = rows.length / sizeof(Hour);
                const Hour *a = rows.bytes;
                NSMutableDictionary *result = [@{
                    @"ns" : @(ns),
                    @"rss" : @(ru.ru_maxrss),
                    @"files" : @(stats.files),
                    @"bytes" : @(stats.bytes),
                    @"errors" : @(stats.errors),
                    @"last_total" : @(count ? a[count - 1].total : 0),
                    @"weekly" : reading(stats.weekly),
                    @"short" : reading(stats.shortTerm)
                } mutableCopy];
                if (!quick) {
                    Count now = time(NULL);
                    ScoreHistory *history = scoreHistory(reports, Codex, five, @"", now, stats.errors != 0);
                    result[@"credits"] = @[
                        @(stats.creditTime), @(stats.credits), @(stats.creditWeekly), @(stats.creditShort)
                    ];
                    result[@"reused"] = @(previous == reports);
                    result[@"overview"] = csv(rows, five);
                    result[@"resets"] = resetCSV(rows, now);
                    result[@"steps"] = intervalCSV(steps, now);
                    result[@"observed"] = stepCSV(steps);
                    result[@"curve"] = curveCSV(quotaCurves(rows, now));
                    result[@"evidence"] = scoreCSV(history, HourlyEvidence);
                    result[@"daily"] = scoreCSV(history, DailyScores);
                    result[@"hourly"] = scoreCSV(history, HourlyScores);
                    if (previous) {
                        result[@"old_overview"] = csv(previous[@""], five);
                        result[@"old_steps"] = intervalCSV(oldSteps, now);
                    }
                }
                previous = reports;
                oldSteps = steps;
                NSData *data = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
                if (!data || fwrite(data.bytes, 1, data.length, stdout) != data.length)
                    return 3;
                putchar('\n');
                fflush(stdout);
            }
        }
    }
}
