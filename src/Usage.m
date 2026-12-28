#import "Usage.h"
#include <fcntl.h>
#include <fts.h>
#include <stdatomic.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#import "CodexResets.h"
#import "CodexSpeed.h"
#import "LiveLogs.h"
#import "LogReader.h"
LogCursor logIdentity(const struct stat *st) {
    return (LogCursor){.inode = (Count)st->st_ino,
                       .size = st->st_size,
                       .mtime = st->st_mtimespec.tv_sec * 1000000000LL + st->st_mtimespec.tv_nsec,
                       .birth = st->st_birthtimespec.tv_sec * 1000000000LL + st->st_birthtimespec.tv_nsec};
}
BOOL canResumeLog(LogCursor saved, LogCursor current) {
    return saved.inode == current.inode && saved.birth == current.birth && saved.size <= current.size &&
           saved.offset >= 0 && saved.offset <= saved.size &&
           (saved.size != current.size || saved.mtime == current.mtime);
}

// The historical reader owns a separate buffer so a long scan cannot block live updates.
BOOL readLog(int fd, LogCursor current, LogCursor *cursor, BOOL claude, BOOL limits, LogBuffer *buffer,
             NSMutableData *out, Count *readBytes, BOOL (^cancelled)(void), BOOL (^flush)(NSData *batch)) {
    Count pos = cursor->offset;
    size_t used = 0, maxLine = (claude ? ClaudeLineSize : CodexLineSize) - 1;
    while (pos < current.size) {
        if (cancelled && cancelled())
            break;
        ssize_t n = pread(fd, buffer->chunk,
                          MIN((Count)sizeof buffer->chunk - ReadPadding, current.size - pos), pos);
        if (n <= 0)
            break;
        *readBytes += n;
        char *s = buffer->chunk, *end = s + n;
        while (s < end) {
            char *nl = memchr(s, '\n', end - s);
            if (nl && !used && (size_t)(nl - s) < maxLine) {
                // Parse complete lines directly. Preserve the next line's prefix
                // because the in-situ JSON reader needs four writable pad bytes.
                char saved[ReadPadding];
                memcpy(saved, nl, sizeof saved);
                parseLogLine(cursor, out, s, nl - s, claude, limits);
                memcpy(nl, saved, sizeof saved);
            } else {
                size_t take = MIN((size_t)((nl ? nl : end) - s), maxLine - used);
                memcpy(buffer->line + used, s, take);
                used += take;
                if (!nl)
                    break;
                parseLogLine(cursor, out, buffer->line, used, claude, limits);
            }
            // Resume on a record boundary, even if this write ended with a partial line.
            cursor->offset = pos + (nl - buffer->chunk) + 1;
            used = 0;
            s = nl + 1;
        }
        pos += n;
        if (flush && out.length >= 2048 * sizeof(Event)) {
            if (!flush(out))
                return NO;
            out.length = 0;
        }
    }
    if (pos != current.size)
        return NO;
    cursor->size = current.size;
    cursor->mtime = current.mtime;
    return YES;
}

NSArray<NSString *> *logFolders(Provider source, BOOL history) {
    return source == Claude && history ? @[ [claudeHome() stringByAppendingPathComponent:@"projects"] ]
           : source == Claude
               ? @[ [claudeHome() stringByAppendingPathComponent:@"projects"], providerLogs() ]
           : source == GeminiCLI ? @[ [geminiHome() stringByAppendingPathComponent:@"tmp"] ]
           : source == Gemini    ? @[]
                                 : @[
                                       [codexHome() stringByAppendingPathComponent:@"sessions"],
                                       [codexHome() stringByAppendingPathComponent:@"archived_sessions"]
                                   ];
}
int visitLogs(Provider source, BOOL history, BOOL (^visit)(FTSENT *)) {
    int failures = 0;
    NSArray *folders = logFolders(source, history);
    time_t cutoff = time(NULL) - 7 * 86400;
    for (NSString *folder in folders) {
        BOOL limits = source == Claude && [folder isEqual:providerLogs()];
        char *paths[] = {(char *)folder.fileSystemRepresentation, NULL};
        FTS *tree = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
        if (!tree) {
            failures++;
            continue;
        }
        FTSENT *f;
        while ((f = fts_read(tree))) {
            if ((f->fts_info == FTS_NS && f->fts_errno != ENOENT) || f->fts_info == FTS_DNR ||
                (f->fts_info == FTS_ERR && f->fts_errno != ENOENT))
                failures++;
            if (f->fts_info != FTS_F || (source == Claude && !history && f->fts_statp->st_mtime < cutoff))
                continue;
            BOOL jsonl = f->fts_namelen > 6 && !strcmp(f->fts_name + f->fts_namelen - 6, ".jsonl");
            BOOL gemini = source == GeminiCLI && !strncmp(f->fts_name, "session-", 8) &&
                          strstr(f->fts_path, "/chats/") &&
                          (jsonl || !strcmp(f->fts_name + f->fts_namelen - 5, ".json"));
            if (limits                ? (!strncmp(f->fts_name, "events.", 7) && strstr(f->fts_name, ".log"))
                : source == GeminiCLI ? gemini
                                      : jsonl)
                @autoreleasepool {
                    if (!visit(f)) {
                        fts_close(tree);
                        return failures;
                    }
                }
        }
        fts_close(tree);
    }
    return failures;
}

static void addTokens(Hour *r, const Event *e) {
    r->total += e->total;
    r->input += e->input;
    r->cached += e->cached;
    r->output += e->output;
    if (e->t3)
        r->t3 += e->total;
}
// Measure token volume from the first observation of one integer threshold to the next.
// A stale concurrent sample below the high-water mark cannot open a second interval.
typedef struct {
    Count previous, start, total;
    double high;
    int opening;
    BOOL initial, gap;
} StepTracker;
static void observeStep(StepTracker *s, Event e, BOOL changed, NSMutableData *steps, Provider source) {
    s->total += e.total;
    if (e.percent < 0 || e.percent > 100 || !isfinite(e.percent))
        return;
    // Codex supplies percentages directly. A near-integer fraction cannot
    // establish a whole step. Other providers convert fractional balances.
    double pct = e.percent;
    if (source != Codex && fabs(pct - round(pct)) < 1e-8)
        pct = round(pct);
    BOOL whole = floor(pct) == pct;
    if (!s->previous || changed) {
        *s = (StepTracker){
            .previous = e.ms, .high = pct, .start = whole ? e.ms : 0, .opening = (int)pct, .initial = YES};
        return;
    }
    // Preserve both endpoints across an observation gap in the same window.
    // A repeated or stale reading after the pause must not discard earlier tokens.
    BOOL afterPause = e.ms - s->previous > 1800000;
    s->gap |= afterPause;
    s->previous = e.ms;
    if (pct <= s->high)
        return;
    s->high = pct;
    if (!whole)
        return;
    // Keep jumps intact. Unknown intermediate thresholds have no timestamps
    // or token counts. Never divide one jump into fabricated observations.
    if (s->start && e.ms > s->start && s->total > 0) {
        QuotaStep row = {.from = s->start,
                         .to = e.ms,
                         .total = s->total,
                         .used = (int)pct,
                         .points = (uint8_t)((int)pct - s->opening),
                         .initial = s->initial,
                         .gap = s->gap};
        [steps appendBytes:&row length:sizeof row];
    }
    s->start = e.ms;
    s->total = 0;
    s->opening = (int)pct;
    // The first sample after a pause can itself be a partial baseline.
    s->initial = afterPause;
    s->gap = NO;
}
BOOL hasWholeSteps(NSData *steps) {
    const QuotaStep *rows = steps.bytes;
    for (NSUInteger i = 0; i < steps.length / sizeof(QuotaStep); i++)
        if (wholeStep(rows[i]))
            return YES;
    return NO;
}
static NSUInteger lowerStep(NSData *steps, Count hour) {
    const QuotaStep *rows = steps.bytes;
    NSUInteger low = 0, high = steps.length / sizeof(QuotaStep);
    while (low < high) {
        NSUInteger mid = low + (high - low) / 2;
        if (rows[mid].to / 3600000 < hour)
            low = mid + 1;
        else
            high = mid;
    }
    return low;
}
NSRange stepRange(NSData *steps, Count startHour, Count endHour) {
    NSUInteger first = lowerStep(steps, startHour);
    return NSMakeRange(first, lowerStep(steps, MAX(startHour, endHour)) - first);
}
// Collapse events sharing a millisecond before assigning the right-closed interval (start, end].
// Raw hourly totals remain available even for tokens outside a comparable interval.
typedef struct {
    Event previous, batch;
    Count prefix, prefixCached, prefixOutput;
    BOOL conflict, broken, newBoundary;
    Count firstPending;
    StepTracker tracker;
    SpeedMix speed;
} Alignment;

// Token identity and quota evidence are independent. Two copies of a turn
// can carry complementary readings or disagree about just one window.
typedef struct {
    Count earliest, reset;
    double percent;
    BOOL present, conflict;
} Sample;
typedef struct {
    Sample weekly, shortTerm;
} Samples;

enum { DeadlineTolerance = 90 };
static void collect(Sample *s, double percent, Count reset, Count now, Count previous,
                    NSIndexSet *retired) {
    if (percent < 0)
        return;
    if (reset < 0 || reset >= (Count)NSNotFound - DeadlineTolerance)
        reset = 0;
    // A delayed notification can still carry genuine local tokens. Discard
    // only the old window's reading, including at the exact expiry second.
    if (now && reset > 0) {
        if (reset <= now || [retired containsIndex:reset])
            return;
        // A same-time copy of the expired window may carry a slightly
        // later deadline, before the new baseline has even been published.
        if (previous > 0 && previous <= now && reset - previous <= DeadlineTolerance)
            return;
    }
    if (percent > 100 || !isfinite(percent)) {
        s->conflict = YES;
        return;
    }
    if (!s->present) {
        *s = (Sample){reset, reset, percent, YES, s->conflict};
        return;
    }
    s->earliest = MIN(s->earliest, reset);
    s->reset = MAX(s->reset, reset);
    // Use the full range. Pairwise comparisons depend on file order for
    // three or more near-identical deadlines.
    if (s->percent != percent || s->reset - s->earliest > DeadlineTolerance)
        s->conflict = YES;
}

static void publish(Sample s, Reading *last, Count now, NSMutableIndexSet *retired) {
    if (!s.present || s.conflict)
        return;
    // Retire an early reset's old deadline and the remaining tolerance
    // around an on-time reset. Neither may reappear on the next scan.
    if (retired && last->reset > 0 && last->reset + DeadlineTolerance > now && s.reset > now &&
        (last->reset <= now || s.percent < last->used) &&
        llabs(s.reset - last->reset) > DeadlineTolerance) {
        [retired removeIndexesInRange:NSMakeRange(0, now)];
        [retired addIndexesInRange:NSMakeRange(MAX(0, last->reset - DeadlineTolerance),
                                               2 * DeadlineTolerance + 1)];
    }
    *last = (Reading){now, s.reset, s.percent};
}

static void closeBatch(Alignment *state, Hour *r, NSMutableData *steps, Provider source) {
    Event e = state->batch, prev = state->previous;
    BOOL changed = prev.ms && e.reset && prev.reset && llabs(e.reset - prev.reset) > DeadlineTolerance;
    BOOL scheduled = changed && prev.reset >= prev.ms / 1000 && prev.reset <= e.ms / 1000;
    BOOL expired = prev.reset && prev.reset <= e.ms / 1000;
    if (state->conflict) {
        r->flags |= Conflict;
        state->tracker = (StepTracker){0};
        state->broken = YES;
        return;
    }
    if (steps) {
        if (e.percent >= 0 && (!e.reset || e.reset <= e.ms / 1000))
            state->tracker = (StepTracker){0};
        else
            observeStep(&state->tracker, e, changed || expired || state->broken, steps, source);
    }
    if (e.percent < 0) {
        if (e.total > 0 && !state->firstPending)
            state->firstPending = e.ms;
        return;
    }
    BOOL gap = !prev.ms || e.ms - prev.ms > 1800000;
    BOOL newHour = r->first < 0;
    if (newHour) {
        BOOL fresh = gap || expired || state->broken ||
                     (state->firstPending && state->firstPending / 3600000 < r->hour) || changed;
        if (fresh) {
            r->flags |= Partial | Single;
            if (prev.ms)
                r->flags |= Interrupted;
            state->prefix = r->total;
            state->prefixCached = r->cached;
            state->prefixOutput = r->output;
            state->speed = (SpeedMix){0};
        } else {
            state->prefix = state->prefixCached = state->prefixOutput = 0;
        }
        r->first = fresh ? e.percent : prev.percent;
        r->startMS = fresh ? e.ms : prev.ms;
    } else {
        r->flags &= ~Single;
        if (gap)
            r->flags |= Gap;
        if (expired && !changed)
            r->flags |= Deadline;
    }
    if (changed) {
        if (scheduled || e.percent < prev.percent) {
            state->newBoundary = YES;
            if (r->boundary) {
                // Only the first reading in this hour can confirm a deadline
                // from a previous hour. Keep it when another reset arrives.
                if (r->boundary < r->hour * 3600)
                    r->deferredReset = r->boundary;
                r->flags |= Conflict;
            }
            r->boundary = scheduled ? prev.reset : e.ms / 1000;
            r->estimated = !scheduled;
            r->priorDeadline = prev.reset;
            r->priorSeen = prev.ms / 1000;
            r->nextDeadline = e.reset;
            r->origin = scheduled ? OriginScheduled : OriginUnknown;
        }
        if (!(newHour && scheduled && prev.reset <= r->hour * 3600))
            r->flags |= Reset;
    }
    if (e.percent < r->last || e.percent < r->first)
        r->flags |= Reversal;
    if (!e.reset || e.reset <= e.ms / 1000)
        r->flags |= Deadline;
    r->last = e.percent;
    r->endMS = e.ms;
    r->seen = e.ms / 1000;
    r->reset = e.reset;
    r->prefix = state->prefix;
    r->unpaired = state->prefix;
    r->unpairedCached = state->prefixCached;
    r->unpairedOutput = state->prefixOutput;
    // Snapshot at the closing timestamp. An unpaired tail never affects speed.
    r->speed = state->speed;
    state->previous = e;
    state->firstPending = 0;
    state->broken = !e.reset || e.reset <= e.ms / 1000;
}
// Persist only numeric keys and aggregated rows between live scans. A new
// provider, quota window or rolling Claude cutoff starts a fresh accumulator.
@interface Accumulator : NSObject {
  @public
    Alignment state;
    Reading weekly, shortTerm;
    NSMutableIndexSet *retiredWeekly, *retiredShort;
    Count latest, cutoff;
    Provider source;
    BOOL five;
    NSMutableData *rows, *steps, *seen;
    NSUInteger keys;
    NSMutableDictionary<NSString *, NSMutableData *> *models;
    CodexSpeeds *speeds;
    NSDictionary *files;
    NSData *originVersion;
    ScanStats credits;
    __weak Reports *published;
    __weak NSData *publishedSteps;
}
@end
@implementation Accumulator
@end

static void collectReadings(Accumulator *acc, Samples *samples, const Event *e) {
    Count now = acc->source == Codex ? e->ms / 1000 : 0;
    collect(&samples->weekly, e->percent, e->reset, now, acc->weekly.reset, acc->retiredWeekly);
    collect(&samples->shortTerm, e->shortPercent, e->shortReset, now, acc->shortTerm.reset,
            acc->retiredShort);
}

static void finishReadings(Accumulator *acc, Alignment *state, Samples samples, Hour *r) {
    Count now = state->batch.ms / 1000;
    publish(samples.weekly, &acc->weekly, now, acc->retiredWeekly);
    publish(samples.shortTerm, &acc->shortTerm, now, acc->retiredShort);
    Sample selected = acc->five ? samples.shortTerm : samples.weekly;
    if (selected.present) {
        state->batch.percent = selected.percent;
        state->batch.reset = selected.reset;
    }
    state->conflict |= selected.conflict;
    if (state->batch.total || selected.present || state->conflict)
        closeBatch(state, r, acc->steps, acc->source);
}

// Zero means unkeyed. The message key is already a 64-bit hash. Avoid one
// NSNumber and one autoreleased lookup per assistant block.
static BOOL repeated(Accumulator *acc, Count key) {
    NSUInteger size = acc->seen.length / sizeof(Count);
    Count *slots = acc->seen.mutableBytes;
    if (acc->keys * 3 >= size * 2) {
        NSUInteger capacity = size ? 2 * size : 256;
        NSMutableData *storage = [NSMutableData dataWithLength:capacity * sizeof(Count)];
        Count *fresh = storage.mutableBytes;
        for (NSUInteger i = 0; i < size; i++)
            if (slots[i]) {
                NSUInteger j = (uint64_t)slots[i] & (capacity - 1);
                while (fresh[j])
                    j = (j + 1) & (capacity - 1);
                fresh[j] = slots[i];
            }
        acc->seen = storage;
        size = capacity;
        slots = fresh;
    }
    NSUInteger i = (uint64_t)key & (size - 1);
    while (slots[i]) {
        if (slots[i] == key)
            return YES;
        i = (i + 1) & (size - 1);
    }
    slots[i] = key;
    acc->keys++;
    return NO;
}
// Copies of a session can differ in their speed metadata. Never let the
// order of directory traversal decide a request's speed. An explicit
// response wins over a request. Conflicting evidence at one level abstains.
static void mergeSpeed(Event *e, const Event *copy, CodexSpeeds *speeds) {
    // Only copies of the same usage increment may fill a missing plan.
    // Distinct events with different (including absent) plans stay mixed.
    if (!e->plan)
        e->plan = copy->plan;
    else if (copy->plan && e->plan != copy->plan)
        e->plan = PlanMixed;
    if (copy->total <= 0)
        return;
    if (e->served && !copy->served)
        return;
    CodexTier a = e->tier ?: [speeds requestedTier:e];
    CodexTier b = copy->tier ?: [speeds requestedTier:copy];
    if (!e->served && copy->served)
        a = b;
    e->served |= copy->served;
    e->tier = a && b && a != b ? TierUnresolved : (a ?: b);
    e->turnKey = 0;
}
// A manual refresh may arrive while the serial background scan is busy.
// Resolve the new hints on the next scan without touching its accumulator here.
static atomic_bool refreshSpeeds;
void refreshCodexSpeeds(void) {
    atomic_store(&refreshSpeeds, YES);
}

// Do this on the snapshot, before copying account evidence to a model.
// A later observation can retroactively confirm an earlier mid-hour reset.
static void alignQuotaHistory(NSMutableData *data) {
    NSIndexSet *split = splitResetHours(boundaries(data));
    Hour *rows = data.mutableBytes;
    Count deadline = 0;
    double peak = 0;
    for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++) {
        Hour *r = &rows[i];
        if ([split containsIndex:r->hour])
            r->flags |= Reset;
        if (!r->reset)
            continue;
        if (r->boundary || llabs(r->reset - deadline) > DeadlineTolerance || r->endMS / 1000 >= deadline)
            peak = 0;
        r->priorPeak = peak;
        deadline = r->reset;
        if (matched(*r) && r->last > r->first)
            peak = MAX(peak, r->last);
    }
}

static Reports *scanLogs(Provider source, BOOL five, ScanStats *stats, NSData **steps, BOOL offline,
                         BOOL index) {
    static Accumulator *prior;
    *stats = (ScanStats){0};
    BOOL claude = source == Claude;
    BOOL local = source == Codex || claude;
    BOOL resolveSpeeds = index && source == Codex;
    // A turn may finish logging after its first token. Refresh the optional
    // metadata snapshot when the hour closes, never on each file append.
    Count cutoff = claude ? time(NULL) / 3600 - 167 : resolveSpeeds ? time(NULL) / 3600 : 0;
    NSString *dir = [cachePath() stringByAppendingPathComponent:providerName(source)];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    if (resolveSpeeds && atomic_exchange(&refreshSpeeds, NO))
        prior = nil;
    if (!local || (prior && (source != prior->source || five != prior->five || cutoff != prior->cutoff ||
                             (steps != NULL) != (prior->steps != nil))))
        prior = nil;
    BOOL incremental = NO;
    __attribute__((objc_precise_lifetime)) LiveLogs *chunks;
    if (local)
        chunks = liveLogs(source, dir, prior ? prior->files : nil, prior ? prior->latest : 0, stats,
                          &incremental);
    else {
        chunks = [LiveLogs new];
        if (source == GeminiCLI) {
            stats->errors += visitLogs(source, NO, ^BOOL(FTSENT *file) {
                NSMutableData *events = [NSMutableData data];
                appendGeminiFile([NSString stringWithUTF8String:file->fts_path], events, stats);
                [chunks add:events offset:0];
                return YES;
            });
        } else {
            NSMutableData *events = [NSMutableData data];
            importGemini(events, stats, offline ? GeminiCachedQuota : GeminiRefreshQuota);
            [chunks add:events offset:0];
        }
    }
    Accumulator *acc = incremental ? prior : [Accumulator new];
    prior = nil;
    if (!incremental) {
        acc->source = source;
        acc->five = five;
        acc->cutoff = cutoff;
        acc->steps = steps ? [NSMutableData data] : nil;
        acc->rows = [NSMutableData data];
        acc->models = [NSMutableDictionary dictionary];
        if (source == Codex) {
            acc->retiredWeekly = [NSMutableIndexSet indexSet];
            acc->retiredShort = [NSMutableIndexSet indexSet];
        }
        if (resolveSpeeds)
            acc->speeds = [CodexSpeeds new];
    }
    acc->files = chunks.files;
    NSMutableData *measurements = acc->steps;
    NSMutableData *rows = acc->rows;
    Alignment state = acc->state;
    Hour *r = rows.length ? (Hour *)rows.mutableBytes + rows.length / sizeof(Hour) - 1 : NULL;
    NSMutableData *modelRows = nil;
    Hour *modelHour = NULL;
    char lastName[80] = {0};
    NSUInteger length;
    EventRun *heap = [chunks heap:&length];
    BOOL unchanged = incremental && !length && !stats->errors;
    Event e;
    Samples samples = {0};
    while (nextEvent(heap, &length, &e)) {
        acc->latest = e.ms;
        if (claude && (e.ms / 3600000 < cutoff || (e.cumulative && repeated(acc, e.cumulative))))
            continue;
        if (state.batch.ms != e.ms) {
            if (state.batch.ms)
                finishReadings(acc, &state, samples, r);
            samples = (Samples){0};
            state.batch = (Event){.ms = e.ms, .percent = -1};
            state.conflict = NO;
        }
        collectReadings(acc, &samples, &e);
        if (!claude && e.cumulative) {
            while (length && heap[0].cursor->ms == e.ms && heap[0].cursor->cumulative == e.cumulative &&
                   !strncmp(e.model, heap[0].cursor->model, sizeof e.model)) {
                Event copy;
                nextEvent(heap, &length, &copy);
                collectReadings(acc, &samples, &copy);
                e.t3 |= copy.t3;
                if (resolveSpeeds)
                    mergeSpeed(&e, &copy, acc->speeds);
            }
        }
        Sample selected = five ? samples.shortTerm : samples.weekly;
        if (!e.total && !selected.present && !selected.conflict)
            continue;
        state.batch.total += e.total;
        Count hour = e.ms / 3600000;
        if (!r || hour != r->hour) {
            state.speed = (SpeedMix){0};
            Hour next = {.hour = hour, .first = -1, .last = -1};
            [rows appendBytes:&next length:sizeof next];
            r = (Hour *)((char *)rows.mutableBytes + rows.length - sizeof next);
        }
        addTokens(r, &e);
        r->unpaired += e.total;
        r->unpairedCached += e.cached;
        r->unpairedOutput += e.output;
        // Check the sum without overflowing on malformed provider counters.
        if (e.total < 0 || e.cached < 0 || e.input < 0 || e.output < 0 || e.cached > e.total ||
            e.total - e.cached - e.output != e.input) {
            r->flags |= InvalidTokens;
            state.conflict = YES;
        }
        if (resolveSpeeds && !(r->flags & InvalidTokens))
            addSpeed(&state.speed, &e, acc->speeds);
        if (e.total > 0) {
            if (!modelRows || strncmp(lastName, e.model, sizeof lastName)) {
                memcpy(lastName, e.model, sizeof lastName);
                NSString *name = [[NSString alloc] initWithBytes:e.model
                                                          length:strnlen(e.model, sizeof e.model)
                                                        encoding:NSUTF8StringEncoding];
                if (!name.length)
                    name = @"Unknown";
                modelRows = acc->models[name];
                if (!modelRows)
                    acc->models[name] = modelRows = [NSMutableData data];
                modelHour = modelRows.length
                                ? (Hour *)modelRows.mutableBytes + modelRows.length / sizeof(Hour) - 1
                                : NULL;
            }
            if (!modelHour || modelHour->hour != hour) {
                Hour next = {.hour = hour, .first = -1, .last = -1};
                [modelRows appendBytes:&next length:sizeof next];
                modelHour = (Hour *)modelRows.mutableBytes + modelRows.length / sizeof(Hour) - 1;
            }
            addTokens(modelHour, &e);
        }
    }
    if (state.batch.ms)
        finishReadings(acc, &state, samples, r);
    state.batch = (Event){0};
    stats->weekly = acc->weekly;
    stats->shortTerm = acc->shortTerm;
    if (source == Codex) {
        NSData *version = codexOriginVersion();
        if (!state.newBoundary && [version isEqual:acc->originVersion]) {
            stats->creditTime = acc->credits.creditTime;
            stats->credits = acc->credits.credits;
            stats->creditWeekly = acc->credits.creditWeekly;
            stats->creditShort = acc->credits.creditShort;
        } else {
            applyCodexOrigins(rows, five, stats);
            acc->originVersion = version;
            acc->credits = *stats;
            unchanged = NO;
        }
    }
    state.newBoundary = NO;
    acc->state = state;
    if (local && !stats->errors)
        prior = acc;
    // Reuse only a snapshot still retained by the renderer. New file
    // checkpoints and read statistics have already advanced above.
    if (unchanged) {
        Reports *snapshot = acc->published;
        if (snapshot) {
            if (steps)
                *steps = acc->publishedSteps ?: [measurements copy];
            return snapshot;
        }
    }
    // The renderer may keep an older result on another queue. Do not mutate its
    // bytes when appending a new batch or assigning account-wide quota evidence.
    rows = [rows mutableCopy];
    NSMutableDictionary<NSString *, NSMutableData *> *models = [NSMutableDictionary dictionary];
    for (NSString *name in acc->models)
        models[name] = [acc->models[name] mutableCopy];
    alignQuotaHistory(rows);
    // The quota belongs to the account. Never assign a shared hour to one model.
    const Hour *aggregate = rows.bytes;
    for (NSMutableData *d in models.allValues) {
        Hour *part = d.mutableBytes;
        NSUInteger j = 0;
        for (NSUInteger i = 0; i < d.length / sizeof(Hour); i++) {
            while (aggregate[j].hour < part[i].hour)
                j++;
            if (aggregate[j].total == part[i].total)
                part[i] = aggregate[j];
            else
                part[i].flags = Mixed;
        }
    }
    if (steps) {
        *steps = [measurements copy];
        acc->publishedSteps = *steps;
    }
    models[@""] = rows;
    Reports *snapshot = [models copy];
    acc->published = snapshot;
    return snapshot;
}
Reports *scan(Provider source, BOOL five, ScanStats *stats, NSData **steps) {
    return scanLogs(source, five, stats, steps, NO, YES);
}
Reports *scanLocal(Provider source, BOOL five, ScanStats *stats, NSData **steps) {
    return scanLogs(source, five, stats, steps, YES, YES);
}
Reports *scanUsage(Provider source, BOOL five, ScanStats *stats, NSData **steps) {
    return scanLogs(source, five, stats, steps, NO, NO);
}
BOOL valid(Hour r) {
    return r.first >= 0 && r.first < 100 && r.last >= r.first && r.last <= 100 &&
           !(r.flags & (Gap | Reset | Mixed | Single | Conflict | Deadline | InvalidTokens));
}
Count matched(Hour r) {
    return valid(r) && r.total > r.unpaired ? r.total - r.unpaired : 0;
}
double perPoint(Hour r) {
    double change = quotaChange(r);
    return matched(r) && change > 0 ? matched(r) / change : NAN;
}
Pool poolHours(NSData *data, Count start, Count end) {
    Pool pool = {0};
    const Hour *rows = data.bytes;
    for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++) {
        Hour r = rows[i];
        if (r.hour < start || r.hour >= end || !matched(r))
            continue;
        if (!r.startMS || r.startMS != pool.endMS)
            pool.runs++;
        pool.endMS = r.endMS;
        pool.tokens += matched(r);
        pool.points += quotaChange(r);
        pool.hours++;
    }
    return pool;
}
// Conditional envelope for the same included observations under +/-0.5 pp per reading.
// Shared endpoints cancel within contiguous runs. No sampling distribution is assumed.
Range roundingScenario(Pool a, Pool b) {
    if (!a.tokens || !b.tokens || a.points <= 0 || b.points <= 0)
        return (Range){NAN, NAN};
    // Eliminate floating-point noise when the nominal lower denominator is zero.
    if (fabs(a.points - a.runs) < 1e-9)
        a.points = a.runs;
    if (fabs(b.points - b.runs) < 1e-9)
        b.points = b.runs;
    double scale = (double)a.tokens / b.tokens;
    double low = scale * fmax(0, b.points - b.runs) / (a.points + a.runs);
    double high = a.points > a.runs ? scale * (b.points + b.runs) / (a.points - a.runs) : INFINITY;
    return (Range){100 * (low - 1), 100 * (high - 1)};
}
double pooledRate(Pool pool) {
    return pool.points > 0 ? pool.tokens / pool.points : NAN;
}
double rollingRate(const Hour *rows, NSUInteger i) {
    if (i < 2)
        return NAN;
    double points = 0, tokens = 0;
    for (NSUInteger j = i - 2; j <= i; j++) {
        Hour r = rows[j];
        if (j > i - 2 && (r.boundary || (r.flags & Interrupted)))
            return NAN;
        if (r.hour != rows[i].hour - (Count)(i - j) || !matched(r))
            return NAN;
        points += quotaChange(r);
        tokens += matched(r);
    }
    return points > 0 ? tokens / points : NAN;
}
NSString *stamp(Count seconds, NSString *format) {
    static NSDateFormatter *df;
    if (!df) {
        df = [NSDateFormatter new];
        df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        df.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:32400];
    }
    df.dateFormat = format;
    return [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:seconds]];
}
NSString *csv(NSData *data, BOOL five) {
    NSMutableString *s =
        [@"KST,total,cached,uncached_input,output,T3,weekly_start,weekly_end,change_pp,pp_"
         @"per_million,flags,tokens_per_pp,tokens_per_pp_3h,matched_tokens,matched_cached,matched_output,"
         @"start_ms,end_ms,boundary_s,flags_mask,hour_utc,unpaired,prefix,prior_peak_pp\n" mutableCopy];
    if (five)
        [s replaceOccurrencesOfString:@"weekly_"
                           withString:@"five_hour_"
                              options:0
                                range:NSMakeRange(0, s.length)];
    const Hour *a = data.bytes;
    for (NSUInteger i = 0; i < data.length / sizeof(Hour); i++) {
        Hour r = a[i];
        time_t local = (r.hour + 9) * 3600;
        struct tm date = {0};
        gmtime_r(&local, &date);
        [s appendFormat:@"%04d-%02d-%02d %02d:00,%lld,%lld,%lld,%lld,%lld,", date.tm_year + 1900,
                        date.tm_mon + 1, date.tm_mday, date.tm_hour, r.total, r.cached, r.input, r.output,
                        r.t3];
        // Round-trip all four binary64 values. Rounding each endpoint to
        // ten significant digits can erase an actual rise or hit the cap.
        if (r.first >= 0)
            [s appendFormat:@"%.17g,%.17g", r.first, r.last];
        else
            [s appendString:@","];
        [s appendString:@","];
        if (valid(r))
            [s appendFormat:@"%.17g", quotaChange(r)];
        [s appendString:@","];
        if (matched(r))
            [s appendFormat:@"%.5f", quotaChange(r) * 1e6 / matched(r)];
        [s appendFormat:@",%@%@%@%@%@%@%@%@%@%@,", r.flags & Partial ? @"partial " : @"",
                        r.flags & Gap ? @"gap " : @"", r.flags & Reset ? @"reset " : @"",
                        r.flags & Reversal ? @"reversal " : @"", r.flags & Mixed ? @"mixed " : @"",
                        r.flags & Single ? @"single " : @"", r.flags & Conflict ? @"conflict " : @"",
                        r.flags & Deadline ? @"deadline " : @"",
                        r.flags & InvalidTokens ? @"invalid " : @"",
                        r.flags & Interrupted ? @"interrupted" : @""];
        // Flags are also exported numerically for independent reconstruction.
        double rate = perPoint(r), rolling = rollingRate(a, i);
        // A tiny positive change can yield a rate larger than a signed
        // counter. Keep the existing nearest-integer rounding in double.
        if (isfinite(rate))
            [s appendFormat:@"%.0f", round(rate)];
        [s appendString:@","];
        if (isfinite(rolling))
            [s appendFormat:@"%.0f", round(rolling)];
        Count amount = matched(r);
        [s appendFormat:@",%lld,%lld,%lld,%lld,%lld,%lld,%d,%lld,%lld,%lld,%.17g\n", amount,
                        amount ? r.cached - r.unpairedCached : 0, amount ? r.output - r.unpairedOutput : 0,
                        r.startMS, r.endMS, r.boundary, r.flags, r.hour, r.unpaired, r.prefix, r.priorPeak];
    }
    return s;
}
NSString *claudeHome(void) {
    return NSProcessInfo.processInfo.environment[@"CLAUDE_CONFIG_DIR"]
               ?: [NSHomeDirectory() stringByAppendingString:@"/.claude"];
}
NSString *codexHome(void) {
    return NSProcessInfo.processInfo.environment[@"CODEX_HOME"]
               ?: [NSHomeDirectory() stringByAppendingString:@"/.codex"];
}
NSString *trackerSetting(NSString *key) {
    // Earlier source builds may have opted out of provider or announcement requests.
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    return env[[@"TBT_" stringByAppendingString:key]] ?: env[[@"TBD_" stringByAppendingString:key]]
             ?: env[[@"TUSD_" stringByAppendingString:key]];
}
static BOOL realDirectory(NSString *path) {
    struct stat info;
    return lstat(path.fileSystemRepresentation, &info) == 0 && S_ISDIR(info.st_mode);
}

NSString *defaultCachePath(NSString *caches) {
    NSString *root = [caches stringByAppendingPathComponent:@"io.github.token-bullshit-tracker"];
    NSString *current = [root stringByAppendingPathComponent:@"v3"];
    if (realDirectory(current))
        return current;
    // Prefer the most recent installation. Never merge independent histories.
    NSString *old = [caches stringByAppendingPathComponent:@"io.github.token-bullshit-detector"];
    if (!realDirectory(old) || !realDirectory([old stringByAppendingPathComponent:@"v3"]))
        old = [caches stringByAppendingPathComponent:@"io.github.token-usage-shitting-detector"];
    NSString *legacy = [old stringByAppendingPathComponent:@"v3"];
    if (!realDirectory(old) || !realDirectory(legacy))
        return current;
    // A single exclusive rename preserves permissions, annotations and snapshots.
    // Never replace a new cache when the app and CLI start simultaneously.
    BOOL existing = realDirectory(root);
    if (renamex_np((existing ? legacy : old).fileSystemRepresentation,
                   (existing ? current : root).fileSystemRepresentation, RENAME_EXCL) == 0)
        return current;
    if (realDirectory(current) || !realDirectory(legacy))
        return current;
    // If the move was denied, continue using the original evidence in place.
    return legacy;
}

NSString *cachePath(void) {
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        path =
            trackerSetting(@"CACHE")
                ?: defaultCachePath([NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches"]);
    });
    return path;
}
