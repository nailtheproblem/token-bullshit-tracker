#pragma once
#import "Providers.h"
#include <fts.h>

// The token history index only needs the original prefix. Live scans keep
// numeric turn state across appends without storing the native identifiers.
typedef struct {
    uint64_t thread, active, context;
    uint8_t tier, reserved[7];
} CodexTurn;
typedef struct {
    Count inode, offset, mtime, size, previous, t3, birth;
    char model[80];
    CodexTurn turn;
} LogCursor;
enum { HistoryCursorBytes = offsetof(LogCursor, turn) };
enum { ClaudeLineSize = 1024 * 1024, CodexLineSize = 32768, ReadPadding = 4 };
typedef struct {
    char chunk[131072 + ReadPadding], line[ClaudeLineSize + ReadPadding];
} LogBuffer;

void parseLogLine(LogCursor *cursor, NSMutableData *out, char *line, size_t length, BOOL claude,
                  BOOL limits);
NSString *defaultCachePath(NSString *caches);
LogCursor logIdentity(const struct stat *st);
BOOL logFingerprint(int fd, Count size, Count *result);
BOOL canResumeLog(LogCursor saved, LogCursor current);
BOOL readLog(int fd, LogCursor current, LogCursor *cursor, BOOL claude, BOOL limits, LogBuffer *buffer,
             NSMutableData *out, Count *readBytes, BOOL (^cancelled)(void), BOOL (^flush)(NSData *batch));
NSArray<NSString *> *logFolders(Provider source, BOOL history);
int visitLogs(Provider provider, BOOL history, BOOL (^visit)(FTSENT *));
