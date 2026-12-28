#pragma once
#import "Usage.h"

// Use only parsed, read-only account snapshots. The JSONL scan itself stays offline.
NSDictionary *creditSample(NSDictionary *result, Count now);
BOOL syncCodexCredits(void);
NSArray *resetAnnouncements(NSDictionary *feed);
BOOL syncAnnouncements(void);
void monitorCodexCredits(ScanStats stats, dispatch_block_t updated);
NSData *codexOriginVersion(void);
void applyCodexOrigins(NSMutableData *rows, BOOL five, ScanStats *stats);
BOOL saveCodexOrigin(Count at, BOOL five, ResetOrigin origin);
NSString *originTitle(ResetOrigin origin);
NSString *originCode(ResetOrigin origin);
NSString *originEvidence(ResetOrigin origin);
