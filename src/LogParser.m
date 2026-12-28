#import "../vendor/yyjson/yyjson.h"
#import "CodexSpeed.h"
#import "LogReader.h"

_Static_assert(ReadPadding >= YYJSON_PADDING_SIZE, "The in-situ reader needs a padded line buffer");

// The log formats use UTC. Convert the common fixed-width form without a
// per-event NSDateFormatter, locale lookup or strptime/timegm round trip.
static int digits(const char *p, int n) {
    int result = 0;
    for (int i = 0; i < n; i++) {
        if (p[i] < '0' || p[i] > '9')
            return -1;
        result = result * 10 + p[i] - '0';
    }
    return result;
}
static Count utc(const char *s, size_t len) {
    if (!s || len < 20 || s[4] != '-' || s[7] != '-' || s[10] != 'T' || s[13] != ':' || s[16] != ':')
        return 0;
    int year = digits(s, 4), month = digits(s + 5, 2), day = digits(s + 8, 2);
    int h = digits(s + 11, 2), m = digits(s + 14, 2), sec = digits(s + 17, 2);
    if (year < 1970 || month < 1 || month > 12 || day < 1 || h < 0 || h > 23 || m < 0 || m > 59 ||
        sec < 0 || sec > 59)
        return 0;
    static const int days[] = {0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365};
    BOOL leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    if (day > days[month] - days[month - 1] + (leap && month == 2))
        return 0;
    int y = year - 1;
    Count before = (year - 1970) * 365 + y / 4 - y / 100 + y / 400 - (1969 / 4 - 1969 / 100 + 1969 / 400);
    Count date = before + days[month - 1] + (leap && month > 2) + day - 1;
    int ms = 0;
    size_t i = 19;
    if (s[i] == '.') {
        i++;
        if (i == len || s[i] < '0' || s[i] > '9')
            return 0;
        for (int place = 100; i < len && s[i] >= '0' && s[i] <= '9'; i++, place /= 10)
            ms += (s[i] - '0') * place;
    }
    if (!((len - i == 1 && s[i] == 'Z') || (len - i == 6 && !memcmp(s + i, "+00:00", 6))))
        return 0;
    return ((date * 24 + h) * 3600 + m * 60 + sec) * 1000 + ms;
}
Count timestamp(NSString *str) {
    if (![str isKindOfClass:NSString.class])
        return 0;
    return utc(str.UTF8String, [str lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
}
void modelName(char *out, id model) {
    NSString *name = [model isKindOfClass:NSString.class] ? model : nil;
    memset(out, 0, 80);
    if (!name.length || ![name getCString:out maxLength:80 encoding:NSUTF8StringEncoding])
        strlcpy(out, "Unknown", 80);
}
static void copyModel(char out[80], yyjson_val *model) {
    const char *s = yyjson_get_str(model);
    size_t n = yyjson_get_len(model);
    memset(out, 0, 80);
    if (s && n && n < 80 && !memchr(s, 0, n))
        memcpy(out, s, n);
    else
        strlcpy(out, "Unknown", 80);
}
static Count integer(yyjson_val *v) {
    if (yyjson_is_int(v))
        return yyjson_get_sint(v);
    double value = yyjson_get_num(v);
    return value >= -0x1p63 && value < 0x1p63 ? (Count)value : 0;
}
#define field(v, k) yyjson_obj_getn((v), k, sizeof(k) - 1)
#define number(v, k) integer(field(v, k))

// Include both terminators to match the existing cache and history keys.
static Count messageKey(const char *message, const char *request) {
    if (!message)
        return 0;
    uint64_t key = 14695981039346656037ULL;
    const char *parts[] = {message, request ?: ""};
    for (int i = 0; i < 2; i++) {
        const unsigned char *p = (const unsigned char *)parts[i];
        do {
            key = (key ^ *p) * 1099511628211ULL;
        } while (*p++);
    }
    return (Count)key;
}
static void claudeEvent(yyjson_val *root, Event *e) {
    yyjson_val *message = field(root, "message"), *usage = field(message, "usage"),
               *model = field(message, "model");
    if (!yyjson_is_obj(usage) || yyjson_equals_str(model, "<synthetic>"))
        return;
    copyModel(e->model, model);
    e->t3 = yyjson_equals_str(field(root, "entrypoint"), "t3-code");
    e->cumulative =
        messageKey(yyjson_get_str(field(message, "id")), yyjson_get_str(field(root, "requestId")));
    e->cached = number(usage, "cache_read_input_tokens");
    e->output = number(usage, "output_tokens");
    Count base;
    if (__builtin_add_overflow(number(usage, "input_tokens"), number(usage, "cache_creation_input_tokens"),
                               &e->input) ||
        __builtin_add_overflow(e->input, e->cached, &base) ||
        __builtin_add_overflow(base, e->output, &e->total) || e->total < 0)
        e->total = 0;
}
static void quota(yyjson_val *w, Event *e) {
    yyjson_val *used = field(w, "used_percent");
    if (!yyjson_is_num(used))
        return;
    switch (number(w, "window_minutes")) {
    case 300:
        e->shortPercent = yyjson_get_num(used);
        e->shortReset = number(w, "resets_at");
        break;
    case 10080:
        e->percent = yyjson_get_num(used);
        e->reset = number(w, "resets_at");
    }
}
static const char *plainString(yyjson_val *v) {
    const char *s = yyjson_get_str(v);
    return s && strlen(s) == yyjson_get_len(v) ? s : NULL;
}
static CodexTier tierValue(yyjson_val *value) {
    if (!value || yyjson_is_null(value))
        return TierMissing;
    const char *s = plainString(value);
    return s && *s ? speedTier(s) : TierUnresolved;
}
static CodexTier tierField(yyjson_val *object) {
    CodexTier snake = tierValue(field(object, "service_tier"));
    CodexTier camel = tierValue(field(object, "serviceTier"));
    return snake && camel && snake != camel ? TierUnresolved : (snake ?: camel);
}
static void codexEvent(yyjson_val *payload, LogCursor *h, Event *e) {
    yyjson_val *model = field(payload, "model"), *info = field(payload, "info"),
               *u = field(info, "last_token_usage");
    if (yyjson_is_str(model))
        copyModel(e->model, model);
    else
        strlcpy(e->model, h->model[0] ? h->model : "Unknown", sizeof e->model);
    e->t3 = (int)h->t3;
    e->cumulative = number(field(info, "total_token_usage"), "total_tokens");
    if (!e->cumulative || e->cumulative != h->previous) {
        e->total = number(u, "total_tokens");
        e->cached = number(u, "cached_input_tokens");
        if (__builtin_sub_overflow(number(u, "input_tokens"), e->cached, &e->input))
            e->input = -1;
        e->output = number(u, "output_tokens");
    }
    if (e->cumulative)
        h->previous = e->cumulative;
    yyjson_val *limits = field(payload, "rate_limits"), *idValue = field(limits, "limit_id");
    if (!idValue || yyjson_is_null(idValue) || yyjson_equals_str(idValue, "codex")) {
        quota(field(limits, "primary"), e);
        quota(field(limits, "secondary"), e);
        e->plan = speedPlan(plainString(field(limits, "plan_type")));
    }
    if (e->total > 0) {
        // An explicit response wins over the requested tier. Never infer a
        // past turn's speed from the current setting or the feature flag.
        e->tier = tierField(field(payload, "response"));
        CodexTier served = tierValue(field(payload, "served_service_tier"));
        if (served)
            e->tier = e->tier && served != e->tier ? TierUnresolved : served;
        e->served = !!e->tier;
        if (!e->tier)
            e->tier = tierField(payload);
        if (!e->tier)
            e->tier = tierField(info);
        if (!e->tier) {
            uint64_t turn = speedIdentifier(plainString(field(payload, "turn_id")));
            BOOL sameTurn = !field(payload, "turn_id") || (turn && turn == h->turn.context);
            if (sameTurn && !strcmp(e->model, h->model)) {
                e->tier = h->turn.tier;
                if (!e->tier)
                    e->turnKey = speedTurnKey(h->turn.thread, h->turn.context);
            } else if (turn && !h->turn.context && !h->turn.tier && yyjson_is_str(model) &&
                       (!h->turn.active || turn == h->turn.active)) {
                // Some token events carry the full identity without a
                // turn_context record. Still require the same lookup key.
                e->turnKey = speedTurnKey(h->turn.thread, turn);
            }
        }
    }
}
void parseLogLine(LogCursor *h, NSMutableData *out, char *line, size_t len, BOOL claude, BOOL limits) {
    if (!len || (claude && len == ClaudeLineSize - 1))
        return;
    memset(line + len, 0, ReadPadding);
    if (limits) {
        if (len < 8192 && strstr(line, "\"rate_limit_event\""))
            @autoreleasepool {
                parseLimit(line, len, out);
            }
        return;
    }
    if (!claude && len == CodexLineSize - 1 && strstr(line, "\"session_meta\"")) {
        // Session metadata may exceed the line cap. Only inspect the prefix.
        h->turn = (CodexTurn){0};
        char *q = strstr(line, "\"originator\"");
        if (q && (q = strchr(q, ':'))) {
            q++;
            q += strspn(q, " \t");
            h->t3 = !strncmp(q, "\"T3 Code\"", 9);
        }
        return;
    }
    // Ignore conversation records before decoding. A damaged turn boundary
    // must never let the last turn's speed leak into a later request.
    BOOL context = !claude && strstr(line, "\"turn_context\"");
    BOOL metadata = !claude && !context && strstr(line, "\"session_meta\"");
    BOOL event = !claude && !context && !metadata && strstr(line, "\"event_msg\"");
    BOOL boundary = event && (strstr(line, "\"task_started\"") || strstr(line, "\"task_complete\"") ||
                              strstr(line, "\"turn_aborted\""));
    if (claude ? !strstr(line, "\"usage\"")
               : !context && !metadata && !boundary && !(event && strstr(line, "\"token_count\"")))
        return;
    // Decode in the reusable line buffer. No strings from the document escape.
    yyjson_doc *doc = len == (claude ? ClaudeLineSize : CodexLineSize) - 1
                          ? NULL
                          : yyjson_read_opts(line, len, YYJSON_READ_INSITU, NULL, NULL);
    if (!doc) {
        if (context || metadata || boundary)
            h->turn = (CodexTurn){.thread = metadata ? 0 : h->turn.thread};
        return;
    }
    yyjson_val *root = yyjson_doc_get_root(doc), *type = field(root, "type"),
               *payload = field(root, "payload");
    if (!claude && yyjson_equals_str(type, "session_meta")) {
        h->turn = (CodexTurn){.thread = speedIdentifier(plainString(field(payload, "id")))};
        h->t3 = yyjson_equals_str(field(payload, "originator"), "T3 Code");
    } else if (!claude && yyjson_equals_str(type, "event_msg") &&
               (yyjson_equals_str(field(payload, "type"), "task_started") ||
                yyjson_equals_str(field(payload, "type"), "task_complete") ||
                yyjson_equals_str(field(payload, "type"), "turn_aborted"))) {
        h->turn = (CodexTurn){.thread = h->turn.thread};
        if (yyjson_equals_str(field(payload, "type"), "task_started"))
            h->turn.active = speedIdentifier(plainString(field(payload, "turn_id")));
    } else if (!claude && yyjson_equals_str(type, "turn_context")) {
        copyModel(h->model, field(payload, "model"));
        uint64_t turn = speedIdentifier(plainString(field(payload, "turn_id")));
        BOOL matches = !h->turn.active || h->turn.active == turn;
        h->turn.context = matches ? turn : 0;
        h->turn.tier = matches ? tierField(payload) : TierUnresolved;
    } else if (claude ? yyjson_equals_str(type, "assistant")
                      : yyjson_equals_str(type, "event_msg") &&
                            yyjson_equals_str(field(payload, "type"), "token_count")) {
        yyjson_val *ts = field(root, "timestamp");
        Event e = {.ms = utc(yyjson_get_str(ts), yyjson_get_len(ts)), .percent = -1, .shortPercent = -1};
        if (e.ms) {
            if (claude)
                claudeEvent(root, &e);
            else
                codexEvent(payload, h, &e);
            if (e.total || e.percent >= 0 || e.shortPercent >= 0)
                [out appendBytes:&e length:sizeof e];
        }
    }
    yyjson_doc_free(doc);
}
