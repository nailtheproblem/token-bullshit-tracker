#pragma once
#import "Providers.h"

// These values are also used in the numeric live cache.
typedef NS_ENUM(uint8_t, CodexTier) { TierMissing, TierStandard, TierFast, TierUltra, TierUnresolved };
typedef NS_ENUM(uint8_t, CodexPlan) {
    PlanMissing,
    PlanPro,
    PlanPlus,
    PlanBusiness,
    PlanEnterprise,
    PlanEdu,
    PlanFree,
    PlanGo,
    PlanOther,
    PlanMixed
};

uint64_t speedIdentifier(const char *uuid);
uint64_t speedTurnKey(uint64_t thread, uint64_t turn);
CodexTier speedTier(const char *name);
CodexPlan speedPlan(const char *name);
NSString *planLabel(int plan);
double speedMultiplier(const char *model, int plan, Count hour, CodexTier tier);
double inputWeight(NSString *model);

// One lazy read-only lookup per scan snapshot. The raw events, without the
// optional lookup, are sufficient for all direct quota and token metrics.
@interface CodexSpeeds : NSObject
- (CodexTier)requestedTier:(const Event *)event;
@end

void addSpeed(SpeedMix *mix, const Event *event, CodexSpeeds *speeds);
