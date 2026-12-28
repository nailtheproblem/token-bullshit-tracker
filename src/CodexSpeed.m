#import "CodexSpeed.h"
#import "../vendor/yyjson/yyjson.h"
#import <CommonCrypto/CommonDigest.h>
#include <ctype.h>
#import <sqlite3.h>
#include <sys/stat.h>

static uint64_t numericKey(const void *data, CC_LONG size) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data, size, digest);
    uint64_t value;
    memcpy(&value, digest, sizeof value);
    return value;
}

uint64_t speedIdentifier(const char *uuid) {
    if (!uuid || strlen(uuid) != 36)
        return 0;
    char canonical[36];
    for (int i = 0; i < 36; i++) {
        char c = uuid[i];
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (c != '-')
                return 0;
        } else if (c >= 'A' && c <= 'F')
            c += 'a' - 'A';
        else if (!(c >= 'a' && c <= 'f') && !(c >= '0' && c <= '9'))
            return 0;
        canonical[i] = c;
    }
    return numericKey(canonical, sizeof canonical);
}

uint64_t speedTurnKey(uint64_t thread, uint64_t turn) {
    uint64_t pair[] = {thread, turn};
    return thread && turn ? numericKey(pair, sizeof pair) : 0;
}

CodexTier speedTier(const char *name) {
    if (!name || !name[0])
        return TierMissing;
    if (!strcmp(name, "default") || !strcmp(name, "standard"))
        return TierStandard;
    if (!strcmp(name, "priority") || !strcmp(name, "fast"))
        return TierFast;
    if (!strcmp(name, "ultrafast"))
        return TierUltra;
    return TierUnresolved;
}

CodexPlan speedPlan(const char *name) {
    if (!name || !name[0])
        return PlanMissing;
    if (!strcmp(name, "pro"))
        return PlanPro;
    if (!strcmp(name, "plus"))
        return PlanPlus;
    if (!strcmp(name, "business") || !strcmp(name, "team"))
        return PlanBusiness;
    if (!strcmp(name, "enterprise"))
        return PlanEnterprise;
    if (!strcmp(name, "edu"))
        return PlanEdu;
    if (!strcmp(name, "free"))
        return PlanFree;
    if (!strcmp(name, "go"))
        return PlanGo;
    return PlanOther;
}

NSString *planLabel(int plan) {
    switch (plan) {
    case PlanPro:
        return @"pro";
    case PlanPlus:
        return @"plus";
    case PlanBusiness:
        return @"business";
    case PlanEnterprise:
        return @"enterprise";
    case PlanEdu:
        return @"edu";
    case PlanFree:
        return @"free";
    case PlanGo:
        return @"go";
    case PlanMixed:
        return @"mixed";
    case PlanOther:
        return @"other";
    default:
        return @"unknown";
    }
}

// ChatGPT plan allowance, not API or overage price.
// https://learn.chatgpt.com/docs/pricing#speed-multipliers (2026-12-27)
// Match exact model slugs. A new model must not inherit a sibling's rate.
typedef struct {
    const char *model;
    double fast, ultra;
    int input;
} Rate;
static const Rate *rateFor(const char *model) {
    static const Rate rates[] = {{"gpt-6.3-astra", 2, 0, 20},   {"gpt-6.2-astra", 2, 6, 20},
                                 {"gpt-6.2-sol", 2, 6, 20},     {"gpt-6.1-sol", 2.5, 8, 20},
                                 {"gpt-6.1-terra", 2.5, 0, 20}, {"gpt-6-astra", 2.5, 8, 10},
                                 {"gpt-6-sol", 2.5, 0, 10},     {"gpt-6-luna", 2.5, 0, 10}};
    for (size_t i = 0; model && i < sizeof rates / sizeof *rates; i++)
        if (!strcmp(model, rates[i].model))
            return &rates[i];
    return NULL;
}

double inputWeight(NSString *model) {
    const Rate *rate = rateFor(model.UTF8String);
    return rate ? rate->input : 1;
}

double speedMultiplier(const char *model, int plan, Count hour, CodexTier tier) {
    if (tier == TierStandard)
        return 1;
    if (plan <= PlanMissing || plan >= PlanOther)
        return 0;
    const Rate *rate = rateFor(model);
    if (!rate)
        return 0;
    if (tier == TierFast) {
        // Business promotion through 2026-12-31. Use the event hour, never today's date.
        if (plan == PlanBusiness && hour < 1798761600LL / 3600)
            return 1;
        return rate->fast;
    }
    // These are the only published Ultrafast plan families. "pro" does
    // not identify the user's sub-tier, so never infer access from it alone.
    return tier == TierUltra && (plan == PlanPro || plan == PlanEnterprise || plan == PlanEdu) ? rate->ultra
                                                                                               : 0;
}

// Lookup data never enters the app's disk cache. Duplicate hints must agree.
// A model fingerprint prevents a stale run selection from crossing a model switch.
typedef struct {
    uint64_t key, model;
    CodexTier tier;
} Hint;

static int compareHint(const void *a, const void *b) {
    uint64_t x = ((const Hint *)a)->key, y = ((const Hint *)b)->key;
    return x < y ? -1 : x > y;
}

static const char *column(sqlite3_stmt *s, int i) {
    const char *v = (const char *)sqlite3_column_text(s, i);
    return v && (int)strlen(v) == sqlite3_column_bytes(s, i) ? v : NULL;
}

static void readHints(NSString *path, const char *sql, NSMutableData *hints,
                      void (^visit)(sqlite3_stmt *)) {
    // /var and /tmp on macOS are aliases of /private/… . SQLite's NOFOLLOW
    // also checks parent directories, so canonicalise just the directory.
    char directory[PATH_MAX];
    if (!path.length || [path isEqual:@"off"] ||
        !realpath(path.stringByDeletingLastPathComponent.fileSystemRepresentation, directory))
        return;
    NSString *parent = [NSFileManager.defaultManager stringWithFileSystemRepresentation:directory
                                                                                 length:strlen(directory)];
    path = [parent stringByAppendingPathComponent:path.lastPathComponent];
    struct stat info;
    if (!path.length || lstat(path.fileSystemRepresentation, &info) || !S_ISREG(info.st_mode))
        return;
    sqlite3 *db = NULL;
    sqlite3_stmt *s = NULL;
    NSUInteger start = hints.length;
    int flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW;
    if (sqlite3_open_v2(path.fileSystemRepresentation, &db, flags, NULL) == SQLITE_OK) {
        sqlite3_db_config(db, SQLITE_DBCONFIG_TRUSTED_SCHEMA, 0, NULL);
        sqlite3_exec(db, "PRAGMA query_only=ON; PRAGMA cache_size=-512", NULL, NULL, NULL);
        if (sqlite3_prepare_v2(db, sql, -1, &s, NULL) == SQLITE_OK) {
            int rc;
            while ((rc = sqlite3_step(s)) == SQLITE_ROW)
                visit(s);
            if (rc != SQLITE_DONE)
                hints.length = start;
        }
    }
    sqlite3_finalize(s);
    sqlite3_close(db);
}

static void t3Hints(NSMutableData *hints) {
    NSString *path = trackerSetting(@"T3_DB");
    if (!path && [codexHome().stringByStandardizingPath
                     isEqual:[NSHomeDirectory() stringByAppendingPathComponent:@".codex"]])
        path = [NSHomeDirectory() stringByAppendingString:@"/.t3/userdata/statev2.sqlite"];
    // The current thread selection can differ from every past turn. Join only
    // the originating run, with strong native references and matching models.
    const char *sql =
        "SELECT json_extract(p.payload_json,'$.nativeThreadRef.nativeId'),"
        "json_extract(t.payload_json,'$.nativeTurnRef.nativeId'),"
        "json_extract(t.payload_json,'$.model'),json_extract(o.value,'$.value') "
        "FROM orchestration_v2_projection_provider_turns t "
        "JOIN orchestration_v2_projection_provider_threads p ON p.provider_thread_id=t.provider_thread_id "
        "JOIN orchestration_v2_projection_run_attempts a ON a.attempt_id=t.run_attempt_id "
        "JOIN orchestration_v2_projection_runs r ON r.run_id=a.run_id "
        "JOIN json_each(r.payload_json,'$.modelSelection.options') o "
        "WHERE t.thread_id=r.thread_id AND t.thread_id=p.thread_id AND t.thread_id=a.thread_id "
        "AND a.provider_thread_id=t.provider_thread_id "
        "AND json_extract(t.payload_json,'$.nativeTurnRef.driver')='codex' "
        "AND json_extract(p.payload_json,'$.nativeThreadRef.driver')='codex' "
        "AND json_extract(t.payload_json,'$.nativeTurnRef.strength')='strong' "
        "AND json_extract(p.payload_json,'$.nativeThreadRef.strength')='strong' "
        "AND json_extract(t.payload_json,'$.model')=json_extract(r.payload_json,'$.modelSelection.model') "
        "AND json_extract(o.value,'$.id')='serviceTier'";
    readHints(path, sql, hints, ^(sqlite3_stmt *s) {
        uint64_t key = speedTurnKey(speedIdentifier(column(s, 0)), speedIdentifier(column(s, 1)));
        const char *model = column(s, 2);
        CodexTier tier = speedTier(column(s, 3));
        if (key && model && *model && strlen(model) < 80 && tier) {
            Hint h = {key, numericKey(model, (CC_LONG)strlen(model)), tier};
            [hints appendBytes:&h length:sizeof h];
        }
    });
}

static void diagnosticHints(NSMutableData *hints) {
    NSString *path = [codexHome() stringByAppendingPathComponent:@"logs_2.sqlite"];
    const char *sql = "SELECT thread_id, feedback_log_body FROM logs "
                      "WHERE target='feedback_tags' AND instr(feedback_log_body,'\"service_tier\"')>0 "
                      "AND length(CAST(feedback_log_body AS BLOB))<65536";
    readHints(path, sql, hints, ^(sqlite3_stmt *s) {
        uint64_t thread = speedIdentifier(column(s, 0));
        const char *body = column(s, 1);
        if (!thread || !body)
            return;
        const char *tags = strstr(body, "tags_json=");
        if (!tags)
            return;
        uint64_t turn = 0;
        for (const char *p = body; (p = strstr(p, "turn_id=")) && p < tags;) {
            const char *value = p + 8;
            if (p != body && (isalnum((unsigned char)p[-1]) || p[-1] == '_')) {
                p = value;
                continue;
            }
            if (tags - value <= 36 || !isspace((unsigned char)value[36]))
                return;
            char raw[37] = {0};
            memcpy(raw, value, 36);
            uint64_t idValue = speedIdentifier(raw);
            if (!idValue || (turn && turn != idValue))
                return;
            turn = idValue;
            p = value + 36;
        }
        if (!turn)
            return;
        tags += 10;
        yyjson_doc *doc = yyjson_read(tags, strlen(tags), 0);
        if (!doc)
            return;
        yyjson_val *tier = yyjson_obj_get(yyjson_doc_get_root(doc), "service_tier");
        const char *value = yyjson_get_str(tier);
        if (value && *value && strlen(value) == yyjson_get_len(tier)) {
            Hint h = {speedTurnKey(thread, turn), 0, speedTier(value)};
            [hints appendBytes:&h length:sizeof h];
        }
        yyjson_doc_free(doc);
    });
}

@implementation CodexSpeeds {
    NSMutableData *_hints;
    uint64_t _previous;
    char _model[80];
    CodexTier _tier;
}
- (CodexTier)requestedTier:(const Event *)event {
    if (!event->turnKey)
        return event->tier;
    if (_previous == event->turnKey && !strncmp(event->model, _model, sizeof _model))
        return _tier;
    if (!_hints) {
        _hints = [NSMutableData data];
        if (![trackerSetting(@"SPEED_METADATA") isEqual:@"off"]) {
            t3Hints(_hints);
            diagnosticHints(_hints);
        }
        if (_hints.length)
            qsort(_hints.mutableBytes, _hints.length / sizeof(Hint), sizeof(Hint), compareHint);
    }
    if (!_hints.length)
        return TierMissing;
    _previous = event->turnKey;
    memcpy(_model, event->model, sizeof _model);
    _tier = TierMissing;
    const Hint *rows = _hints.bytes;
    NSUInteger n = _hints.length / sizeof(Hint), low = 0, high = n;
    while (low < high) {
        NSUInteger mid = low + (high - low) / 2;
        if (rows[mid].key < _previous)
            low = mid + 1;
        else
            high = mid;
    }
    uint64_t hash = numericKey(_model, (CC_LONG)strnlen(_model, sizeof _model));
    for (; low < n && rows[low].key == _previous; low++) {
        if (rows[low].model && rows[low].model != hash)
            continue;
        if (_tier && _tier != rows[low].tier)
            return _tier = TierUnresolved;
        _tier = rows[low].tier;
    }
    return _tier;
}
@end

void addSpeed(SpeedMix *mix, const Event *e, CodexSpeeds *speeds) {
    if (e->total <= 0)
        return;
    int plan = e->plan;
    if (mix->hasPlan && mix->plan != plan)
        mix->plan = PlanMixed;
    else
        mix->plan = plan;
    mix->hasPlan = YES;
    CodexTier tier = e->tier;
    if (!tier && e->turnKey)
        tier = [speeds requestedTier:e];
    if (plan == PlanOther || !speedMultiplier(e->model, plan, e->ms / 3600000, tier)) {
        mix->unknown += e->total;
        return;
    }
    if (!e->served)
        mix->requested += e->total;
    SpeedTokens *bucket = tier == TierFast ? &mix->fast : tier == TierUltra ? &mix->ultra : NULL;
    if (bucket) {
        bucket->total += e->total;
        bucket->cached += e->cached;
        bucket->output += e->output;
    }
}
