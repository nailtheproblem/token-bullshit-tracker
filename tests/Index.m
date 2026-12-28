#import "../src/BullshitIndex.h"
#import "../src/CodexSpeed.h"
#include <assert.h>

// UTC hour number corresponding to midnight in KST.
static const Count today = 500007;
static Hour row(Count hour, double cost, int tokens) {
    return (Hour){.hour = hour,
                  .total = tokens,
                  .cached = tokens * 8 / 10,
                  .output = tokens / 100,
                  .input = tokens * 19 / 100,
                  .first = 1,
                  .last = 1 + cost,
                  .startMS = hour * 3600000,
                  .endMS = (hour + 1) * 3600000};
}
static NSMutableData *fixture(double cost) {
    NSMutableData *data = [NSMutableData data];
    for (int day = -3; day <= 0; day++) {
        for (int hour = 0; hour < 4; hour++) {
            Hour h = row(today + day * 24 + hour, day ? 1 : cost, 1000);
            [data appendBytes:&h length:sizeof h];
        }
    }
    return data;
}
static ScorePeriod *score(NSData *data) {
    return scoreHistory(@{@"" : data, @"A" : data}, Codex, NO, @"", (today + 24) * 3600, NO).days[0];
}
static void tokensPerPercent(void) {
    Hour samples[] = {row(today, 1, 10000000), row(today + 1, 3, 90000000), row(today + 2, 0, 20000000),
                      row(today + 3, 7, 12000000)};
    NSData *data = [NSData dataWithBytes:samples length:sizeof samples];
    Reports *account = @{@"" : data}; // No historical peers or model metadata.
    Count cutoff = (today + 3) * 3600;
    ScoreHistory *history = scoreHistory(account, Codex, NO, @"", cutoff, NO);
    ScorePeriod *day = history.days.firstObject;
    assert(day.partial && day.active == 3 && day.raw == 120000000 && isnan(day.score));
    assert(day.measured.tokens == day.raw && day.measured.hours == 3 && day.measured.points == 4);
    assert(day.tokensPerPercent == 30000000);
    NSArray<ScorePeriod *> *hours = [history hoursForDay:0];
    assert(hours.count == 3 && isnan(hours[0].tokensPerPercent));
    assert(hours[1].tokensPerPercent == 30000000 && hours[2].tokensPerPercent == 10000000);
    assert(isnan(scoreHistory(account, Codex, NO, @"", cutoff, YES).days[0].tokensPerPercent));

    Hour partial = row(today, 2, 12000000);
    partial.unpaired = 2000000;
    partial.flags = Partial;
    day = score([NSData dataWithBytes:&partial length:sizeof partial]);
    assert(day.tokensPerPercent == 6000000 && day.measured.tokens == 10000000);
    partial.last = 1.25;
    assert(score([NSData dataWithBytes:&partial length:sizeof partial]).tokensPerPercent == 48000000);
    int excluded[] = {Gap, Single, Conflict, Deadline, Reset, Mixed, InvalidTokens};
    for (NSUInteger i = 0; i < sizeof excluded / sizeof *excluded; i++) {
        partial.flags = excluded[i];
        day = score([NSData dataWithBytes:&partial length:sizeof partial]);
        assert(isnan(day.tokensPerPercent) && !day.measured.hours && day.raw == 12000000);
    }
    Count at = today * 3600000;
    QuotaStep list[] = {{.to = at - 1, .points = 1, .initial = YES},
                        {.to = at, .points = 2},
                        {.to = at + 3599999, .points = 1},
                        {.to = at + 3600000, .points = 1, .gap = YES},
                        {.to = at + 86400000, .points = 1}};
    NSData *steps = [NSData dataWithBytes:list length:sizeof list];
    assert(!wholeStep(list[0]) && !wholeStep(list[1]) && wholeStep(list[2]));
    assert(!wholeStep(list[3]) && !hasWholeSteps([NSData dataWithBytes:&list[3] length:sizeof list[3]]));
    assert(hasWholeSteps(steps) && !hasWholeSteps(nil));
    assert(NSEqualRanges(stepRange(steps, today, today + 1), NSMakeRange(1, 2)));
    assert(NSEqualRanges(stepRange(steps, today, today + 24), NSMakeRange(1, 3)));
    assert(!stepRange(steps, today + 2, today + 3).length && !stepRange(nil, 0, today).length);
    ScoreHistory *early = scoreHistory(account, Codex, NO, @"", (today + 1) * 3600 + 1, NO);
    assert([early intervals:steps forPeriod:early.days[0] hourly:NO].length == 2);
    assert([history intervals:steps forPeriod:history.days[0] hourly:NO].length == 3);
    assert([history intervals:steps forPeriod:hours[1] hourly:YES].length == 1);
    assert(![history intervals:steps forPeriod:nil hourly:NO].length);
}
static void bands(void) {
    assert(severity(NAN) == -1 && severity(0) == 0 && severity(100) == 4);
    assert(excessShare(0, 5) == 0 && excessShare(10, 5) == 50 && excessShare(40, 10) == 75);
    assert(excessShare(30, 0) == 100 && isnan(excessShare(-1, 0)));
    for (int i = 1; i <= 4; i++) {
        assert(severity(i * 20 - .0001) == i - 1);
        assert(severity(i * 20) == i);
        assert(severity(excessShare(7, 7 * (1 - i * .2))) == i);
    }
    double last = 0;
    for (int i = 0; i < 100000; i++) {
        double value = excessShare(i, 900);
        assert(value >= last && value >= 0 && value <= 100);
        last = value;
    }
}
static void pooling(void) {
    ScorePeriod *d = score(fixture(2));
    assert((today + 9) % 24 == 0 && d.start == today);
    assert(d.status == ScoreReady && !d.partial && d.score == 50 && d.actual == 8 && d.expected == 4);
    assert(d.hours == 4 && d.coverage == 100 && d.referenceDays == 3 && d.referenceHours == 12);
    assert(d.matches[0].target.runs == 1 && d.matches[0].reference.runs == 3);
    assert(fabs(d.low - 100 * 2. / 7) < 1e-9 && fabs(d.high - 100 * 6. / 9) < 1e-9);
    assert(d.omitLow == 50 && d.omitHigh == 50 && d.noCache == 50 && d.noDips == 50);
    assert([roundingStatus(d) isEqual:@"Lower level possible"]);
    assert(score(fixture(0)).score == 0 && score(fixture(.25)).score == 0);
    assert([roundingStatus(score(fixture(.25))) isEqual:@"No excess"]);
    assert([roundingStatus(score(fixture(1.25))) isEqual:@"Inconclusive"]);
    assert([roundingStatus(score(fixture(8))) isEqual:@"Level holds"]);
    NSMutableData *data = fixture(2);
    Hour *h = data.mutableBytes;
    h[0] = row(h[0].hour, 0, 1000);
    h[1] = row(h[1].hour, 2, 1000);
    h[12].flags = Reversal;
    h[12].last = 5;
    h[13].last = 1;
    d = score(data);
    assert(d.status == ScoreReady && d.score == 50);
    assert(d.dips == 1 && d.noDips == 25);
    h[13].startMS++;
    assert(score(data).matches[0].target.runs == 2);
}
static void liveUpdates(void) {
    NSMutableData *a = fixture(2);
    NSMutableData *b = [a mutableCopy];
    Hour *rows = b.mutableBytes;
    Count cutoff = (today + 3) * 3600;
    Reports *prior = @{@"" : a}, *latest = @{@"" : b};
    rows[15].total++;
    assert(sameClosedReports(prior, latest, cutoff));
    assert(!sameClosedReports(prior, latest, cutoff + 3600));
    rows[15].boundary = cutoff - 1;
    assert(!sameClosedReports(prior, latest, cutoff));
    rows[15].boundary = cutoff + 1;
    assert(sameClosedReports(prior, latest, cutoff));
    rows[15].deferredReset = cutoff - 1;
    assert(!sameClosedReports(prior, latest, cutoff));
    rows[15].deferredReset = 0;
    rows[14].flags |= Gap;
    assert(!sameClosedReports(prior, latest, cutoff));
    assert(!sameClosedReports(prior, @{}, cutoff));
}
static void safeguards(void) {
    NSMutableData *data = fixture(2);
    Hour *h = data.mutableBytes;
    h[0].cached = 700;
    assert(score(data).status == ShortReference);
    h[0].cached = 750;
    assert(score(data).status == ScoreReady); // Inclusive five point cache limit.
    h[0].output = 21;
    assert(score(data).status == ShortReference);
    h[0].output = 20;
    assert(score(data).status == ScoreReady);
    h[0].output = 4; // Within 1 pp, outside a factor of two.
    assert(score(data).status == ShortReference);
    h[0] = row(today - 29 * 24, 1, 1000);
    assert(score(data).status == ShortReference);
    h[0] = row(today - 28 * 24, 1, 1000);
    assert(score(data).status == ScoreReady);
    h[12].flags = Gap;
    h[13].flags = Reset;
    assert(score(data).status == FewHours);
    h[12] = row(h[12].hour, 1, 10000);
    h[12].flags = Conflict;
    h[13].flags = 0;
    assert(score(data).status == LowCoverage);
    for (int i = 12; i < 16; i++)
        h[i] = row(h[i].hour, 1, 500);
    assert(score(data).status == LowExposure);
    h[12] = row(h[12].hour, 1, 1500);
    assert(score(data).status == ScoreReady);
    assert(scoreHistory(@{@"" : data, @"Unknown" : data}, Codex, NO, @"", (today + 24) * 3600, NO)
               .days[0]
               .status == MissingReadings);
    assert(
        scoreHistory(@{@"" : data, @"A" : data}, Codex, NO, @"", (today + 24) * 3600, YES).days[0].status ==
        SourceFailure);
    ScorePeriod *partial =
        scoreHistory(@{@"" : data, @"A" : data}, Codex, NO, @"", (today + 3) * 3600 + 20, NO).days[0];
    assert(partial.partial && partial.hours == 3 && partial.status == LowExposure);
}
static void standardize(void) {
    NSMutableData *a = fixture(2), *b = fixture(3), *all = [NSMutableData data];
    Hour *rows = b.mutableBytes;
    for (int i = 0; i < 16; i++) {
        rows[i] = row(rows[i].hour + 5, i < 12 ? 3 : 6, i < 12 ? 3000 : 6000);
    }
    for (int i = 0; i < 4; i++) {
        [all appendBytes:(const Hour *)a.bytes + 4 * i length:4 * sizeof(Hour)];
        [all appendBytes:rows + 4 * i length:4 * sizeof(Hour)];
    }
    Reports *reports = @{@"" : all, @"A" : a, @"B" : b};
    ScorePeriod *d = scoreHistory(reports, Codex, NO, @"", (today + 24) * 3600, NO).days[0];
    assert(d.supportedModels == 2 && d.referenceHours == 24 && d.referenceDays == 3);
    assert(d.expected == 28 && d.actual == 32 && d.score == 12.5);
    assert(scoreHistory(reports, Codex, NO, @"B", (today + 24) * 3600, NO).days[0].score == 0);
}
static ScoreHistory *hourlyReport(NSData *data, Count cutoff, BOOL failed) {
    return scoreHistory(@{@"" : data, @"A" : data}, Codex, YES, @"", cutoff * 3600 + 30, failed);
}
static void lateResets(void) {
    NSMutableData *data = fixture(2);
    NSData *model = data.copy; // Only the account sees the boundary.
    Hour *h = data.mutableBytes;
    h[13].boundary = today * 3600 + 1800;
    ScoreHistory *history = hourlyReport(data, today + 1, NO);
    ScorePeriod *first = [history hoursForDay:0][0];
    assert(first.status == MissingReadings && first.resets == 1 && isnan(first.score));
    assert(!h[12].flags);
    Reports *reports = @{@"" : data, @"A" : model};
    history = scoreHistory(reports, Codex, YES, @"A", (today + 24) * 3600, NO);
    assert([history hoursForDay:0][3].status == MissingReadings);
    assert([history hoursForDay:0][2].status == ScoreReady);
    assert(history.days[0].hours == 3 && history.days[0].score == 50);

    h[13].boundary = today * 3600;
    first = [hourlyReport(data, today + 1, NO) hoursForDay:0][0];
    assert(first.status == ScoreReady && first.score == 50 && first.resets == 1);
    h[1].boundary = h[0].hour * 3600 + 1800;
    history = hourlyReport(data, today + 24, NO);
    assert(history.days[0].status == ShortReference);
    assert([history hoursForDay:0][0].status == ShortReference);

    // A second reset in a later observation hour must not reinstate the first
    // as the twelfth peer. The model-only data carries neither marker.
    h[1].deferredReset = h[1].boundary;
    h[1].boundary = h[1].hour * 3600;
    history = scoreHistory(reports, Codex, YES, @"A", (today + 24) * 3600, NO);
    assert(history.days[3].resetMask == 3 && history.days[3].resets == 2);
    assert(history.days[0].status == ShortReference);
    assert([history hoursForDay:0][0].status == ShortReference);
}
static void hourlyScoring(void) {
    NSMutableData *data = fixture(2);
    Hour *h = data.mutableBytes;
    h[12].last = 1; // Valid flat reading.
    h[13].last = 5; // Observed 4 pp vs. expected 1 pp.
    h[14].boundary = (today + 2) * 3600 + 30;
    h[14].flags = Reset;
    h[15] = row(today + 23, 1, 500);
    ScoreHistory *history = hourlyReport(data, today + 24, NO);
    NSArray<ScorePeriod *> *hours = [history hoursForDay:0];
    assert(hours.count == 4 && [history hoursForDay:0] == hours && ![history hoursForDay:4].count);
    assert(hours[0].start == today + 23 && hours[0].status == LowHourlyExposure && isnan(hours[0].score));
    assert(hours[1].status == MissingReadings && hours[1].resets == 1 && hours[0].resets == 0);
    assert(history.days[0].resetMask == (1u << 2));
    assert(hours[2].status == ScoreReady && hours[2].score == 75 && hours[2].hours == 1);
    assert(hours[2].actual == 4 && hours[2].expected == 1 && hours[2].referenceHours == 12);
    assert(hours[3].status == ScoreReady && hours[3].score == 0 && !hours[3].partial);
    assert(hours[3].start == today && hours[3].referenceDays == 3 && hours[3].coverage == 100);
    assert(history.days[0].status == LowExposure);
    assert([history hoursForDay:1][0].status == ShortReference);
    assert([history hoursForDay:0][2].score == hours[2].score);
    assert([hourlyReport(data, today + 24, YES) hoursForDay:0][2].status == SourceFailure);
    ScoreHistory *open = hourlyReport(data, today + 1, NO);
    assert(open.days[0].partial && [open hoursForDay:0].count == 1);
    assert(![open hoursForDay:0][0].partial && [open hoursForDay:0][0].start == today);
    assert([hourlyReport(data, today, NO) hoursForDay:0][0].start < today);
    assert(![hourlyReport(NSData.data, today, NO) hoursForDay:0].count);
    // The last reference hour must not be replaced by an earlier hour today.
    h[0] = row(today - 28 * 24, 1, 1000);
    assert([hourlyReport(data, today + 2, NO) hoursForDay:0][0].referenceHours == 12);
    h[0].hour--;
    assert([hourlyReport(data, today + 2, NO) hoursForDay:0][0].status == ShortReference);
    h[0] = row(today - 3 * 24, 1, 1000);
    // Coverage is computed on this single hour. Use a token mix that stays comparable.
    h[13].total = 2001;
    h[13].unpaired = 1001;
    assert([hourlyReport(data, today + 2, NO) hoursForDay:0][0].status == LowCoverage);
    h[13].total = 1998;
    h[13].unpaired = 999;
    assert([hourlyReport(data, today + 2, NO) hoursForDay:0][0].status == LowHourlyExposure);
    h[13].total = 2000;
    h[13].unpaired = 1000;
    assert([hourlyReport(data, today + 2, NO) hoursForDay:0][0].status == ScoreReady);
}
static void speedRules(void) {
    Count cutoff = timestamp(@"2027-01-01T00:00:00Z") / 3600000;
    const char *slug = "gpt-6.3-astra";
    assert(speedMultiplier(slug, PlanBusiness, cutoff - 1, TierFast) == 1);
    assert(speedMultiplier(slug, PlanBusiness, cutoff, TierFast) == 2);
    assert(speedMultiplier("gpt-6.1-terra", PlanBusiness, cutoff, TierFast) == 2.5);
    assert(speedMultiplier(slug, PlanPro, cutoff - 1, TierFast) == 2);
    assert(speedMultiplier(slug, PlanMissing, cutoff, TierFast) == 0);
    assert(speedMultiplier(slug, PlanPro, cutoff, TierUltra) == 0);
    assert(speedMultiplier("gpt-6.2-sol", PlanPlus, cutoff, TierUltra) == 0);
    assert(speedMultiplier("gpt-6.2-sol", PlanEnterprise, cutoff, TierUltra) == 6);
    assert(speedMultiplier("gpt-6-astra", PlanEdu, cutoff, TierUltra) == 8);
    assert(speedIdentifier("bad") == 0 && !speedTurnKey(12, 0) && !speedTurnKey(0, 12));

    NSMutableData *data = fixture(2);
    Hour *h = data.mutableBytes;
    for (int i = 0; i < 16; i++) {
        h[i].speed.plan = PlanPro;
        if (i >= 12)
            h[i].speed.fast = (SpeedTokens){1000, 800, 10};
    }
    ScoreHistory * (^report)(void) = ^{
        return scoreHistory(@{@"" : data, @"gpt-6.3-astra" : data}, Codex, NO, @"", (today + 24) * 3600,
                            NO);
    };
    ScorePeriod *d = report().days[0];
    assert(d.score == 0 && d.matches.firstObject.speedAdjustment == 2);
    assert([speedSummary(d) isEqual:@"Fast 100.0%"]);
    h[12].speed = (SpeedMix){.plan = PlanPro, .unknown = 1000};
    d = report().days[0];
    assert(d.speedSkipped == 1 && d.score == 0 && d.actual == 6 && d.measured.points == 8);
    assert(d.hours == 3 && d.coverage == 75 && d.tokensPerPercent == 500);
    h[0].speed.unknown = 1; // Even one unknown token in the reference excludes that hour.
    d = report().days[0];
    assert(d.status == ShortReference && isnan(d.matches.firstObject.speedAdjustment));
}
int main(void) {
    @autoreleasepool {
        bands();
        tokensPerPercent();
        pooling();
        safeguards();
        liveUpdates();
        standardize();
        hourlyScoring();
        lateResets();
        speedRules();
        puts("Five levels, model matching, coverage and stress checks verified");
    }
}
