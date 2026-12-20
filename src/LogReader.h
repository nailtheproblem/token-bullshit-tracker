#pragma once
#import "Providers.h"
#include <fts.h>

// Header layout also belongs to the v3 live cache. Keep cached cursors compatible.
typedef struct {
    Count inode, offset, mtime, size, previous, t3, birth;
    char model[80];
} LogCursor;
typedef struct {
    char chunk[524288], line[1024 * 1024];
} LogBuffer;

NSString *defaultCachePath(NSString *caches);
LogCursor logIdentity(const struct stat *st);
BOOL canResumeLog(LogCursor saved, LogCursor current);
BOOL readLog(int fd, LogCursor current, LogCursor *cursor, BOOL claude, BOOL limits, LogBuffer *buffer,
             NSMutableData *out, Count *readBytes, BOOL (^cancelled)(void), BOOL (^flush)(NSData *batch));
int visitLogs(Provider provider, BOOL history, BOOL (^visit)(FTSENT *));
