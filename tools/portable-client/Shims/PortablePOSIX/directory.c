#include "PortablePOSIX.h"

#include <stdio.h>
#include <string.h>

int32_t posix_dirstat(const char *path, int64_t *size, uint64_t *count) {
    struct posix_DIR *directory = posix_opendir(path);
    if (directory == NULL) {
        return -1;
    }
    struct posix_dirent *entry;
    while ((entry = posix_readdir(directory)) != NULL) {
        char child[4096];
        struct posix_stat info;
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0 || snprintf(child, sizeof(child), "%s/%s", path, entry->d_name) >= (int)sizeof(child) || posix_lstat(child, &info) != 0) {
            continue;
        }
        *count += 1;
        *size += info.st_blocks * 512;
        if ((info.st_mode & POSIX_S_IFMT) == POSIX_S_IFDIR) {
            posix_dirstat(child, size, count);
        }
    }
    posix_closedir(directory);
    return 0;
}
