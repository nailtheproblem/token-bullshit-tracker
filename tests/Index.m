#import "../src/BullshitIndex.h"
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
static ScoreDay *score(NSData *data) {
    return scoreHistory(@{@"" : data, @"A" : data}, Codex, NO, @"", (today + 24) * 3600, NO).days[0];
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
    ScoreDay *d = score(fixture(2));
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
    ScoreDay *partial =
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
    ScoreDay *d = scoreHistory(reports, Codex, NO, @"", (today + 24) * 3600, NO).days[0];
    assert(d.supportedModels == 2 && d.referenceHours == 24 && d.referenceDays == 3);
    assert(d.expected == 28 && d.actual == 32 && d.score == 12.5);
    assert(scoreHistory(reports, Codex, NO, @"B", (today + 24) * 3600, NO).days[0].score == 0);
}
int main(void) {
    @autoreleasepool {
        bands();
        pooling();
        safeguards();
        liveUpdates();
        standardize();
        puts("Five levels, model matching, coverage and stress checks verified");
    }
}
