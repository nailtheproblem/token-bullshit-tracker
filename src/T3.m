#import "Usage.h"

NSString *t3Path(void) {
    return NSProcessInfo.processInfo.environment[@"TUSD_T3_SUMMARY"]
               ?: [NSHomeDirectory() stringByAppendingString:@"/.t3/userdata/usage-summary-cache-v1.json"];
}
static NSString *string(id x) {
    return [x isKindOfClass:NSString.class] ? x : @"";
}
static Count count(id n) {
    return [n isKindOfClass:NSNumber.class] ? MAX(0, [n longLongValue]) : 0;
}

// A snapshot is a separate accounting source. Adding it to the live reports
// would count the same local sessions twice. Ignore paths, costs and content.
NSDictionary *t3Summary(void) {
    NSString *path = t3Path();
    if ([NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileSize > 8 * 1024 * 1024)
        return @{};
    NSData *contents = [NSData dataWithContentsOfFile:path];
    id root = contents ? [NSJSONSerialization JSONObjectWithData:contents options:0 error:nil] : nil;
    if (![root isKindOfClass:NSDictionary.class] || ![root[@"entries"] isKindOfClass:NSArray.class])
        return @{};
    NSDictionary *latest = nil;
    for (id entry in root[@"entries"]) {
        if (![entry isKindOfClass:NSDictionary.class])
            continue;
        NSDictionary *s = entry[@"summary"];
        if (![s isKindOfClass:NSDictionary.class] || ![s[@"buckets"] isKindOfClass:NSArray.class])
            continue;
        if (!latest || [string(s[@"readAt"]) compare:string(latest[@"readAt"])] == NSOrderedDescending)
            latest = s;
    }
    if (!latest)
        return @{};
    NSMutableDictionary *grouped = [NSMutableDictionary dictionary];
    NSMutableArray *daily = [NSMutableArray array];
    for (id b in latest[@"buckets"]) {
        if (![b isKindOfClass:NSDictionary.class])
            continue;
        NSDictionary *t = b[@"totals"];
        NSString *provider = string(b[@"provider"]), *model = string(b[@"model"]), *day = string(b[@"day"]);
        if (!provider.length || !model.length || !day.length || ![t isKindOfClass:NSDictionary.class])
            continue;
        Count input = count(t[@"uncachedInputTokens"]) + count(t[@"cacheCreationTokens"]);
        Count cached = count(t[@"cachedInputTokens"]), output = count(t[@"outputTokens"]);
        if (!(input + cached + output))
            continue;
        NSArray *key = @[ provider, model ];
        NSMutableDictionary *row = grouped[key];
        if (!row)
            grouped[key] = row = [@{@"provider" : provider, @"model" : model} mutableCopy];
        NSDictionary *values = @{
            @"total" : @(input + cached + output),
            @"input" : @(input),
            @"cached" : @(cached),
            @"output" : @(output)
        };
        for (NSString *field in values)
            row[field] = @(count(row[field]) + count(values[field]));
        NSMutableDictionary *record = [values mutableCopy];
        record[@"day"] = day;
        record[@"provider"] = provider;
        record[@"model"] = model;
        [daily addObject:record];
    }
    NSArray *models = [grouped.allValues sortedArrayUsingDescriptors:@[
        [NSSortDescriptor sortDescriptorWithKey:@"total" ascending:NO],
        [NSSortDescriptor sortDescriptorWithKey:@"model" ascending:YES]
    ]];
    NSISO8601DateFormatter *formatter = [NSISO8601DateFormatter new];
    formatter.formatOptions =
        NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
    NSDate *read = [formatter dateFromString:string(latest[@"readAt"])];
    formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime;
    if (!read)
        read = [formatter dateFromString:string(latest[@"readAt"])];
    NSDateFormatter *kst = [NSDateFormatter new];
    kst.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    kst.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:32400];
    kst.dateFormat = @"MMM d, HH:mm 'KST'";
    return @{
        @"displayTime" : read ? [kst stringFromDate:read] : string(latest[@"readAt"]),
        @"models" : models,
        @"daily" : daily,
        @"since" : string(latest[@"sinceDay"]),
        @"until" : string(latest[@"untilDay"]),
        @"readAt" : string(latest[@"readAt"]),
        @"zone" : string(latest[@"timeZone"])
    };
}
static NSString *quoted(NSString *text) {
    NSString *s = [text stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""];
    if (s.length && [@"=+-@\t\n\r" containsString:[s substringToIndex:1]])
        s = [@"'" stringByAppendingString:s];
    return [NSString stringWithFormat:@"\"%@\"", s];
}
NSString *t3CSV(NSDictionary *summary) {
    NSMutableString *s =
        [@"day,provider,model,total,uncached_input_and_writes,cached,output\n" mutableCopy];
    for (NSDictionary *r in summary[@"daily"])
        [s appendFormat:@"%@,%@,%@,%@,%@,%@,%@\n", quoted(r[@"day"]), quoted(r[@"provider"]),
                        quoted(r[@"model"]), r[@"total"], r[@"input"], r[@"cached"], r[@"output"]];
    return s;
}
