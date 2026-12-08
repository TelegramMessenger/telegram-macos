#include "DeveloperSocket.h"
#include <dirent.h>
#include <fcntl.h>
#include <poll.h>
#include <stddef.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

static BOOL connectSocket(int fd, const struct sockaddr *address, socklen_t length) {
    if (fcntl(fd, F_SETFL, O_NONBLOCK) < 0) return NO;
    if (connect(fd, address, length) == 0) return YES;
    if (errno != EINPROGRESS) return NO;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 5;
    struct pollfd item = { .fd = fd, .events = POLLOUT };
    for (;;) {
        NSTimeInterval remaining = deadline - NSProcessInfo.processInfo.systemUptime;
        if (remaining <= 0) break;
        int status = poll(&item, 1, (int)ceil(remaining * 1000));
        if (status < 0 && errno == EINTR) continue;
        if (status < 0) return NO;
        if (status == 0) break;
        int error = 0;
        socklen_t size = sizeof(error);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) != 0) return NO;
        if (!error) return YES;
        errno = error;
        return NO;
    }
    errno = ETIMEDOUT;
    return NO;
}

@implementation DeveloperSocket

- (instancetype)initWithPath:(NSString *)name listening:(BOOL)listening {
    self = [super init];
    if (!self) return nil;
    _descriptor = -1;
    const char *path = name.fileSystemRepresentation;
    struct sockaddr_un address = {0};
    if (!path || path[0] != '/' || strlen(path) >= sizeof(address.sun_path)) {
        errno = ENAMETOOLONG;
        return nil;
    }
    size_t length = strlen(path) + 1;
    memcpy(address.sun_path, path, length);
    address.sun_family = AF_UNIX;
    address.sun_len = offsetof(struct sockaddr_un, sun_path) + length;
    _descriptor = socket(AF_UNIX, SOCK_STREAM, 0);
    if (_descriptor < 0 || fcntl(_descriptor, F_SETFD, FD_CLOEXEC) < 0) return nil;
    const struct sockaddr *endpoint = (const struct sockaddr *)&address;
    if (listening) {
        if (bind(_descriptor, endpoint, address.sun_len) != 0) return nil;
    } else if (!connectSocket(_descriptor, endpoint, address.sun_len)) {
        return nil;
    }
    return self;
}

- (BOOL)listen {
    return listen(_descriptor, 8) == 0;
}

- (void)invalidate {
    if (_descriptor >= 0) {
        close(_descriptor);
        _descriptor = -1;
    }
}

- (void)dealloc {
    if (_descriptor >= 0) close(_descriptor);
}

@end

NSArray<NSString *> *LoomDirectoryNames(int descriptor, NSInteger limit) {
    int fd = openat(descriptor, ".", O_DIRECTORY | O_RDONLY | O_CLOEXEC);
    if (fd < 0) return nil;
    DIR *directory = fdopendir(fd);
    if (!directory) {
        close(fd);
        return nil;
    }
    NSMutableArray *names = [NSMutableArray array];
    errno = 0;
    struct dirent *entry;
    while ((entry = readdir(directory))) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
        NSString *name = [NSString stringWithUTF8String:entry->d_name];
        if (!name || names.count >= limit) {
            closedir(directory);
            return nil;
        }
        [names addObject:name];
        errno = 0;
    }
    BOOL complete = errno == 0;
    closedir(directory);
    return complete ? names : nil;
}
