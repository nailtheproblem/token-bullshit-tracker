#pragma once
#import "BullshitIndex.h"
#import "Trends.h"

typedef NS_ENUM(int, TerminalPage) { HoursPage, ModelsPage, IndexPage, ResetsPage, TrendsPage, T3Page };
typedef NS_ENUM(int, LineTone) { Plain, Title, Header, Selected, Hint, Warning };

@interface TerminalLine : NSObject
@property (nonatomic) NSString *text;
@property (nonatomic) LineTone tone;
@end

// Presentation state belongs to the main queue. Only the worker reads logs.
@interface TerminalView : NSObject
@property (nonatomic) TerminalPage page;
@property (nonatomic) Provider provider;
@property (nonatomic) NSString *model;
@property (nonatomic) BOOL five, monthly, hourlyIndex, help, loading;
@property (nonatomic) int offset, selected, pageSize, count;
@property (nonatomic) TrendMetric metric;
@property (nonatomic) Reports *reports;
@property (nonatomic) NSData *steps;
@property (nonatomic) BOOL showSteps, compareScores;
@property (nonatomic) int stepOffset;
@property (nonatomic) ScanStats stats;
@property (nonatomic) History *history;
@property (nonatomic) NSDictionary *summary;
@property (nonatomic, readonly) NSArray<NSString *> *models;
- (NSArray<TerminalLine *> *)linesForWidth:(int)width height:(int)height now:(Count)now;
@end

int runTerminal(Provider provider, BOOL five, NSString *model);
