#import "BullshitIndex.h"
#import "CodexResets.h"
#import "Curve.h"
#import "Terminal.h"
#import "Trends.h"
#include <sys/stat.h>
#include <unistd.h>

static NSString *model = @"";
static Provider source;
static BOOL five, listModels, resets, curve, steps, indexReport, indexEvidence;
static BOOL hourlyIndex;
static int report(BOOL watch) {
    @autoreleasepool {
        double start = NSProcessInfo.processInfo.systemUptime;
        ScanStats stats = {0};
        NSData *points = nil;
        Reports *reports = (indexReport || indexEvidence) && !steps
                               ? scan(source, five, &stats, NULL)
                               : scanUsage(source, five, &stats, steps ? &points : NULL);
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
        if (indexReport && steps) {
            printf("%s", intervalCSV(stats.errors ? nil : points, time(NULL)).UTF8String);
            return stats.errors ? 1 : 0;
        }
        if (indexReport || indexEvidence) {
            ScoreHistory *history =
                scoreHistory(reports, source, five, model, time(NULL), stats.errors > 0);
            ScoreExport format = indexEvidence ? HourlyEvidence : hourlyIndex ? HourlyScores : DailyScores;
            printf("%s", scoreCSV(history, format).UTF8String);
            return stats.errors ? 1 : 0;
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
            printf("Token BS Tracker    %s KST\n\n", stamp(time(NULL), @"MMM d HH:mm:ss").UTF8String);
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
                    printf("%5g pp", quotaChange(r));
                    if (matched(r))
                        printf("  %8.4f", quotaChange(r) * 1e6 / matched(r));
                    else
                        printf("         -");
                } else
                    printf("       -         -");
                double rate = perPoint(r), rolling = rollingRate(a, i);
                if (isfinite(rate))
                    printf(" %14.0f", round(rate));
                else
                    printf("              -");
                if (isfinite(rolling))
                    printf(" %12.0f", round(rolling));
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
static int trends(BOOL monthly, NSInteger filter, const char *date, TrendMetric metric,
                  TrendDetail detail) {
    Count now = time(NULL);
    int first = 0, periods = (date || detail != PeriodDetail) ? 1 : TrendPeriods;
    if (date) {
        struct tm tm = {0};
        char *end = strptime(date, "%Y-%m-%d", &tm);
        int day = tm.tm_mday;
        Count hour = timegm(&tm) / 3600 - 9;
        if (!end || *end || strlen(date) != 10 || day != tm.tm_mday || hour < 0 ||
            (first = periodOffset(now, monthly, hour)) < 0) {
            fprintf(stderr, "Expected a current or past period in YYYY-MM-DD format (KST).\n");
            return 2;
        }
    }
    double start = NSProcessInfo.processInfo.systemUptime;
    History *history = readHistory(filter, nil, nil);
    if (model.length) {
        BOOL found = NO;
        for (HistorySeries *series in history.series)
            if ([series.model isEqual:model])
                found = YES;
        if (!found) {
            fprintf(stderr, "Model unavailable in local history.\n");
            return 2;
        }
    }
    for (int i = 0; i < periods; i++) {
        @autoreleasepool {
            TrendReport *r = trendReport(history, now, monthly, first + i, filter, model, metric);
            NSString *text = trendCSV(r, detail);
            if (i)
                text = [text substringFromIndex:NSMaxRange([text rangeOfString:@"\n"])];
            printf("%s", text.UTF8String);
        }
    }
    fprintf(stderr, "%d files, %lld log bytes read, %lld excluded, %d errors, %.2f ms\n", history.files,
            history.bytes, history.excluded, history.errors,
            (NSProcessInfo.processInfo.systemUptime - start) * 1000);
    return history.errors ? 1 : 0;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        umask(0077);
        if (argc == 2 && !strcmp(argv[1], "--version")) {
            puts("Token BS Tracker 1.10.0 (build 13)");
            return 0;
        }
        if (argc == 2 && !strcmp(argv[1], "--sync-announcements"))
            return syncAnnouncements() ? 0 : 1;
        if (argc == 2 && !strcmp(argv[1], "--sync-resets")) {
            if (syncCodexCredits())
                return 0;
            fprintf(stderr, "Codex reset credit data unavailable. Check the signed-in Codex CLI.\n");
            return 1;
        }
        BOOL watch = NO, t3 = NO, week = NO, month = NO, daily = NO, hourly = NO, hasMetric = NO;
        BOOL tui = NO, explicitCSV = NO, hasModel = NO;
        int sources = 0;
        const char *date = NULL;
        TrendMetric metric = TotalVolume;
        for (int i = 1; i < argc; i++) {
            if (!strcmp(argv[i], "--tui") || (i == 1 && !strcmp(argv[i], "tui")))
                tui = YES;
            else if (!strcmp(argv[i], "--watch"))
                watch = YES;
            else if (!strcmp(argv[i], "--csv"))
                explicitCSV = YES;
            else if (!strcmp(argv[i], "--models"))
                listModels = YES;
            else if (!strcmp(argv[i], "--week"))
                week = YES;
            else if (!strcmp(argv[i], "--month"))
                month = YES;
            else if (!strcmp(argv[i], "--period") && !date && i + 1 < argc)
                date = argv[++i];
            else if (!strcmp(argv[i], "--daily"))
                daily = YES;
            else if (!strcmp(argv[i], "--hourly"))
                hourly = YES;
            else if (!strcmp(argv[i], "--metric") && !hasMetric && i + 1 < argc) {
                hasMetric = YES;
                NSUInteger index = [@[ @"total", @"uncached", @"input", @"cache", @"output" ]
                    indexOfObject:[NSString stringWithUTF8String:argv[++i]]];
                if (index == NSNotFound)
                    return 2;
                metric = (TrendMetric)index;
            } else if (!strcmp(argv[i], "--codex") || !strcmp(argv[i], "--claude") ||
                       !strcmp(argv[i], "--gemini") || !strcmp(argv[i], "--gemini-cli")) {
                source = !strcmp(argv[i], "--codex")    ? Codex
                         : !strcmp(argv[i], "--claude") ? Claude
                         : !strcmp(argv[i], "--gemini") ? Gemini
                                                        : GeminiCLI;
                sources++;
            } else if (!strcmp(argv[i], "--5h"))
                five = YES;
            else if (!strcmp(argv[i], "--index"))
                indexReport = YES;
            else if (!strcmp(argv[i], "--index-evidence"))
                indexEvidence = YES;
            else if (!strcmp(argv[i], "--steps"))
                steps = YES;
            else if (!strcmp(argv[i], "--curve"))
                curve = YES;
            else if (!strcmp(argv[i], "--resets"))
                resets = YES;
            else if (!strcmp(argv[i], "--t3"))
                t3 = YES;
            else if (!strcmp(argv[i], "--model") && !hasModel && i + 1 < argc) {
                hasModel = YES;
                model = [NSString stringWithUTF8String:argv[++i]];
                if (!model.length)
                    return 2;
            } else {
                puts("Token BS Tracker\nUsage: tbt --tui [--codex | --claude | --gemini | --gemini-cli] "
                     "[--5h] [--model NAME]\n"
                     "       tbt [--codex | --claude | --gemini | --gemini-cli] [--5h] "
                     "[--resets | --curve | "
                     "--steps] "
                     "[--models | "
                     "--model NAME] [--csv | --watch]\n"
                     "       tbt [--codex | --claude | --gemini] [--5h] [--model NAME]\n"
                     "           --index [--daily | --hourly] | --index-evidence\n"
                     "       tbt --index --steps [--codex | --claude | --gemini] [--5h]\n"
                     "       tbt --week | --month [--period YYYY-MM-DD] [--daily | --hourly]\n"
                     "           [--codex | --claude | --gemini | --gemini-cli] [--model NAME]\n"
                     "           [--metric total|uncached|input|cache|output]\n"
                     "       tbt --version    Show the release and build number\n"
                     "       tbt --sync-announcements    Update public Codex reset dates\n"
                     "       tbt --sync-resets    Read the current Codex reset balance\n"
                     "       tbt --t3    Export daily T3 Code model totals from its local snapshot");
                return strcmp(argv[i], "--help") ? 2 : 0;
            }
        }
        if ((indexReport || indexEvidence) &&
            ((indexReport && indexEvidence) || watch || t3 || week || month || resets || curve ||
             (steps && (indexEvidence || daily || hourly || model.length)) || listModels ||
             source == GeminiCLI))
            return 2;
        if (sources > 1)
            return 2;
        if (tui) {
            if (watch || explicitCSV || t3 || week || month || daily || hourly || hasMetric || date ||
                indexReport || indexEvidence || resets || curve || steps || listModels ||
                (five && source == GeminiCLI)) {
                fputs("--tui accepts a provider, --5h and --model NAME only.\n", stderr);
                return 2;
            }
            return runTerminal(source, five, model);
        }
        if (week || month) {
            if ((week && month) || (daily && hourly) || watch || t3 || five || resets || curve || steps ||
                listModels)
                return 2;
            return trends(month, sources ? source : AllSources, date, metric,
                          daily    ? DayDetail
                          : hourly ? HourDetail
                                   : PeriodDetail);
        }
        if (indexReport && daily && hourly)
            return 2;
        hourlyIndex = indexReport && hourly;
        if (date || (!indexReport && (daily || hourly)) || hasMetric)
            return 2;
        if (t3) {
            if (watch || sources || five || resets || curve || steps || listModels || model.length)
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
