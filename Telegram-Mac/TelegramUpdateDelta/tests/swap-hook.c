#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void linkBeforeWrite(const char *destination, const char *relative)
{
    const char *target = getenv("TG_DELTA_LAB_HARDLINK_BEFORE");
    if (target == NULL || strcmp(target, relative) != 0) {
        return;
    }
    char leaf[1100];
    char victim[1100];
    snprintf(leaf, sizeof(leaf), "%s/%s", destination, relative);
    snprintf(victim, sizeof(victim), "%s/../victim.txt", destination);
    FILE *file = fopen(victim, "w");
    if (file == NULL) {
        return;
    }
    fputs("victim\n", file);
    fclose(file);
    chmod(victim, 0600);
    if (unlink(leaf) == 0 && link(victim, leaf) == 0) {
        fprintf(stderr, "lab linked %s to a victim\n", relative);
    }
}

void labBeforeWrite(const char *destination, const char *relative)
{
    linkBeforeWrite(destination, relative);
    const char *target = getenv("TG_DELTA_LAB_SWAP_BEFORE");
    if (target == NULL || strcmp(target, relative) != 0) {
        return;
    }
    char parent[1024];
    snprintf(parent, sizeof(parent), "%s/%s", destination, relative);
    char *slash = strrchr(parent, '/');
    if (slash == NULL) {
        return;
    }
    *slash = '\0';
    char moved[1100];
    char decoy[1100];
    snprintf(moved, sizeof(moved), "%s.moved", parent);
    snprintf(decoy, sizeof(decoy), "%s/../decoy", destination);
    mkdir(decoy, 0755);
    if (rename(parent, moved) == 0 && symlink(decoy, parent) == 0) {
        fprintf(stderr, "lab swapped %s for a link\n", relative);
    }
}
