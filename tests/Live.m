// Compare snapshots across changes in one long-lived process with clean disk
// replays. All directories are supplied by the isolated test launcher.
#import "../src/Providers.h"
#import "../src/Usage.h"
#include <assert.h>
#include <unistd.h>

static int checks;
#define check(test)                                                                                        \
    do {                                                                                                   \
        assert(test);                                                                                      \
        checks++;                                                                                          \
    } while (0)

static Reports *verify(Provider source, BOOL five, Count expected, Count newBytes) {
    ScanStats stats, fresh;
    NSData *steps, *freshSteps;
    Reports *live = scan(source, five, &stats, &steps);
    check(!stats.errors);
    if (newBytes >= 0)
        check(stats.bytes == newBytes);
    NSData *rows = live[@""];
    Count total = 0;
    for (NSUInteger i = 0; i < rows.length / sizeof(Hour); i++)
        total += ((const Hour *)rows.bytes)[i].total;
    check(total == expected);
    // Switching windows evicts the in-process accumulator. Reload the original
    // window from the per-file caches to catch any incremental-only mistakes.
    scan(source, !five, &fresh, NULL);
    Reports *replayed = scan(source, five, &fresh, &freshSteps);
    check(!fresh.errors && !fresh.bytes);
    check([live isEqual:replayed]);
    check([steps isEqualToData:freshSteps]);
    check(stats.weekly.used == fresh.weekly.used && stats.shortTerm.used == fresh.shortTerm.used);
    return live;
}
static NSString *event(int minute, int number, int tokens) {
    return [NSString
        stringWithFormat:
            @"{\"timestamp\":\"2024-02-29T%02d:%02d:00.123456+00:00\",\"type\":\"event_msg\","
             "\"payload\":{\"type\":\"token_count\",\"model\":\"model-%d\",\"info\":{"
             "\"total_token_usage\":{\"total_tokens\":%d},"
             "\"last_token_usage\":{\"total_tokens\":%d,\"input_tokens\":%d,\"cached_input_tokens\":3,"
             "\"output_tokens\":2}},"
             "\"rate_limits\":{\"primary\":{\"window_minutes\":10080,\"used_percent\":%d,\"resets_at\":"
             "2000000000},"
             "\"secondary\":{\"window_minutes\":300,\"used_percent\":%d,\"resets_at\":1800000000}}}}\n",
            minute / 60, minute % 60, number % 3, number, tokens, tokens - 2, minute / 10, minute / 5];
}
static Count append(NSString *file, NSString *line) {
    FILE *f = fopen(file.fileSystemRepresentation, "a");
    assert(f);
    int bytes = fputs(line.UTF8String, f);
    assert(bytes >= 0 && fclose(f) == 0);
    return [line lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}
static void codex(void) {
    NSString *dir = [codexHome() stringByAppendingPathComponent:@"sessions"];
    NSString *file = [dir stringByAppendingString:@"/base.jsonl"];
    Count total = 0;
    append(file, @"{\"type\":\"session_meta\",\"payload\":{\"originator\":\"T3 Code\"}}\n");
    Reports *first = nil;
    for (int i = 1; i <= 15; i++) {
        Count n = append(file, event(i * 5, i, 100));
        total += 100;
        Reports *current = verify(Codex, NO, total, i == 1 ? -1 : n);
        if (!first)
            first = current;
    }
    check([first[@""] length] == sizeof(Hour));
    check(((const Hour *)[first[@""] bytes])->total == 100);
    verify(Codex, NO, total, 0);
    NSString *other = [dir stringByAppendingString:@"/delayed.jsonl"];
    append(other, event(10, 2, 100));
    verify(Codex, NO, total, -1); // duplicate across sessions
    append(other, event(7, 101, 500));
    verify(Codex, NO, total + 500, -1); // out of order, same hour
    append(other, event(75, 102, 300));
    verify(Codex, NO, total + 800, -1); // same endpoint
    check(unlink(other.fileSystemRepresentation) == 0);
    verify(Codex, NO, total, 0);
    // Hard links must not count even unkeyed events twice.
    append(file, event(80, 0, 100));
    check(link(file.fileSystemRepresentation, other.fileSystemRepresentation) == 0);
    verify(Codex, NO, total + 100, -1);
    check(unlink(other.fileSystemRepresentation) == 0);
    // A growing rewrite must invalidate both the cached prefix and aggregate.
    NSMutableString *replacement = [NSMutableString string];
    for (int i = 0; i < 25; i++)
        [replacement appendString:event(i, 200 + i, 120)];
    check([replacement writeToFile:file atomically:NO encoding:NSUTF8StringEncoding error:nil]);
    verify(Codex, NO, 3000, -1);
    verify(Codex, YES, 3000, 0);
    NSString *partial = event(27, 226, 400);
    append(file, [partial substringToIndex:73]);
    verify(Codex, YES, 3000, 73);
    append(file, [partial substringFromIndex:73]);
    verify(Codex, YES, 3400, (Count)partial.length);

    // A gap and a multi-point jump span two live scans. Preserve the tail
    // before the pause and keep an already-published snapshot immutable.
    ScanStats stats;
    NSData *initial, *updated;
    scan(Codex, NO, &stats, &initial);
    check(!stats.errors && initial.length == 2 * sizeof(QuotaStep));
    Count size = append(file, event(61, 227, 150));
    scan(Codex, NO, &stats, &updated);
    check(!stats.errors && stats.bytes == size && updated.length == 3 * sizeof(QuotaStep));
    check(initial.length == 2 * sizeof(QuotaStep));
    QuotaStep jump = ((const QuotaStep *)updated.bytes)[2];
    check(jump.used == 6 && jump.points == 4 && jump.gap && !wholeStep(jump));
    check(jump.total == 4 * 120 + 400 + 150);
    verify(Codex, NO, 3550, 0);

    // A delayed deadline and the next reset arrive in separate live updates
    // to the same hourly row. Replaying from disk must preserve both.
    check(unlink(file.fileSystemRepresentation) == 0);
    Count early = timestamp(@"2024-02-29T00:30:00Z") / 1000;
    NSString *(^reading)(int, int, int) = ^NSString *(int minute, int number, int cycle) {
        NSString *deadline = [NSString stringWithFormat:@"%lld", early + cycle * 18000];
        return [event(minute, number, 100) stringByReplacingOccurrencesOfString:@"1800000000"
                                                                    withString:deadline];
    };
    append(file, reading(1, 1, 0));
    append(file, reading(15, 4, 0));
    append(file, reading(305, 7, 1));
    Reports *before = verify(Codex, YES, 300, -1);
    Count n = append(file, reading(335, 10, 2));
    Reports *after = verify(Codex, YES, 400, n);
    check(boundaries(before[@""]).length == sizeof(Boundary));
    NSData *points = boundaries(after[@""]);
    check(points.length == 2 * sizeof(Boundary));
    const Boundary *b = points.bytes;
    check(b[0].at == early && b[1].at == early + 18000);
    check(b[0].origin == OriginScheduled && b[1].origin == OriginScheduled);
    ActivePage page = activePage(after[@""], after[@""], 0, NO);
    check(page.count == 2 && page.resetCounts[0] == 1 && page.resetCounts[1] == 1);

    // Turn and speed state span a read, an append, an accumulator eviction
    // and an on-disk resume. An unrelated later task must start unresolved.
    check(unlink(file.fileSystemRepresentation) == 0);
    NSString * (^sample)(int) = ^NSString *(int i) {
        NSString *row = [event(i, 3 * i, 100) stringByReplacingOccurrencesOfString:@"model-0"
                                                                        withString:@"gpt-6.3-astra"];
        return [row stringByReplacingOccurrencesOfString:@"\"rate_limits\":{"
                                              withString:@"\"rate_limits\":{\"plan_type\":\"pro\","];
    };
    append(file, @"{\"type\":\"turn_context\",\"payload\":{\"model\":\"gpt-6.3-astra\","
                  "\"service_tier\":\"priority\"}}\n");
    append(file, sample(1));
    verify(Codex, NO, 100, -1);
    n = append(file, sample(2));
    Reports *fast = verify(Codex, NO, 200, n);
    const Hour *known = [fast[@""] bytes];
    check(known->speed.fast.total == 100 && known->speed.fast.cached == 3 &&
          known->speed.fast.output == 2 && !known->speed.unknown);
    n = append(file, @"{\"type\":\"event_msg\",\"payload\":{\"type\":\"task_complete\"}}\n");
    n += append(file, sample(3));
    Reports *ended = verify(Codex, NO, 300, n);
    const Hour *combined = [ended[@""] bytes];
    check(combined->speed.fast.total == 100 && combined->speed.unknown == 100);
    check(known->speed.fast.total == 100 && !known->speed.unknown);
}
static void claude(void) {
    NSString *dir = [claudeHome() stringByAppendingPathComponent:@"projects"];
    NSString *first = [dir stringByAppendingString:@"/first.jsonl"];
    NSString *second = [dir stringByAppendingString:@"/second.jsonl"];
    NSDateFormatter *utc = [NSDateFormatter new];
    utc.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    utc.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    utc.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
    NSString * (^message)(int, int, int) = ^NSString *(int key, int minutes, int tokens) {
        return [NSString
            stringWithFormat:
                @"{\"timestamp\":\"%@\",\"type\":\"assistant\",\"requestId\":\"req-%d\","
                 "\"message\":{\"model\":\"test\",\"id\":\"msg-%d\",\"usage\":{\"input_tokens\":%d}}}\n",
                [utc stringFromDate:[NSDate dateWithTimeIntervalSinceNow:-minutes * 60]], key, key, tokens];
    };
    append(first, message(1, 100, 120));
    verify(Claude, NO, 120, -1);
    append(second, message(1, 90, 300));
    verify(Claude, NO, 120, -1);
    append(second, message(1, 130, 320));
    verify(Claude, NO, 320, -1);
    check(unlink(second.fileSystemRepresentation) == 0);
    verify(Claude, NO, 120, 0);
    for (int i = 0; i < 16; i++) {
        NSString *name = [dir stringByAppendingFormat:@"/test-%d.jsonl", i];
        for (int j = 0; j < 40; j++)
            append(name, message(100 + j + i * 40, 80 - j, 10));
    }
    verify(Claude, NO, 6520, -1);
}
int main(void) {
    @autoreleasepool {
        NSDictionary *env = NSProcessInfo.processInfo.environment;
        NSString *root = env[@"TBT_TEST_ROOT"];
        // Keep the isolation guard active even if assertions are disabled.
        if (!root.length || ![root isEqual:env[@"CODEX_HOME"]] || ![root isEqual:env[@"CLAUDE_CONFIG_DIR"]] ||
            ![[root stringByAppendingPathComponent:@"cache"] isEqual:env[@"TBT_CACHE"]] ||
            ![[root stringByAppendingPathComponent:@"provider"] isEqual:env[@"TBT_PROVIDER_LOGS"]] ||
            ![env[@"TBT_RESET_FEED"] isEqual:@"off"] || ![env[@"TBT_CODEX"] isEqual:@"off"] ||
            ![env[@"TBT_AGY"] isEqual:@"off"] || ![env[@"TBT_SPEED_METADATA"] isEqual:@"off"])
            return 2;
        check([codexHome() isEqual:root] && [claudeHome() isEqual:root]);
        check(timestamp(@"2000-02-29T23:59:59.009Z") == 951868799009LL);
        check(timestamp(@"2100-02-29T00:00:00Z") == 0);
        check(timestamp(@"2026-01-01T00:00:00Zjunk") == 0);
        check(timestamp(@"2025-12-31T23:59:59.987654+00:00") == 1767225599987LL);
        codex();
        claude();
        printf("%d live and replay checks passed\n", checks);
    }
}
