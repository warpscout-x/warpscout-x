#import <Foundation/Foundation.h>
#include <string.h>

char *WarpAccountSupportPath(void) {
    @autoreleasepool {
        NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
            NSApplicationSupportDirectory, NSUserDomainMask, YES);
        const char *path = paths.firstObject.fileSystemRepresentation;
        return path == NULL ? NULL : strdup(path);
    }
}
