#define main updateDeltaMain
#include "../main.c"
#undef main

static uint8_t *readRegularFile(const char *path, size_t *size)
{
    int descriptor = openRegular(path);
    if (descriptor < 0) {
        return NULL;
    }
    uint8_t *bytes = readDescriptor(descriptor, size);
    close(descriptor);
    return bytes;
}

int main(int argc, char *argv[])
{
    if (argc > 2 && strcmp(argv[1], "--parents") == 0) {
        int root = open(argv[2], O_RDONLY | O_DIRECTORY);
        for (int index = 3; index < argc; index++) {
            const char *leaf = NULL;
            bool missing = false;
            int folder = parentFolder(root, argv[index], &leaf, &missing);
            printf("%s\t%s\n", argv[index], folder >= 0 || missing ? "folders" : "not-folders");
            if (folder >= 0) {
                close(folder);
            }
        }
        return 0;
    }
    if (argc == 5 && strcmp(argv[1], "--patch") == 0) {
        size_t oldSize = 0;
        size_t patchSize = 0;
        uint8_t *old = readRegularFile(argv[2], &oldSize);
        uint8_t *patch = readRegularFile(argv[4], &patchSize);
        if (old == NULL || patch == NULL) {
            return 2;
        }
        size_t newSize = 0;
        uint8_t *result = applyPatch(old, oldSize, patch, patchSize, &newSize);
        if (result == NULL) {
            fprintf(stderr, "Corrupt patch\n");
            return 1;
        }
        FILE *output = fopen(argv[3], "w");
        fwrite(result, 1, newSize, output);
        fclose(output);
        return 0;
    }
    if (argc == 3 && strcmp(argv[1], "--open") == 0) {
        int descriptor = openRegular(argv[2]);
        printf("%s\n", descriptor >= 0 ? "opened" : "refused");
        return 0;
    }
    if (argc == 3 && strcmp(argv[1], "--measure") == 0) {
        uint64_t bytes = 0;
        uint64_t entries = 0;
        bool measured = treeBytes(argv[2], true, &bytes, &entries);
        printf("%s %llu %llu\n", measured ? "measured" : "unmeasurable", bytes, entries);
        return 0;
    }
    for (int index = 1; index < argc; index++) {
        printf("%s\t%s\n", argv[index], safeEntryPath(argv[index]) ? "safe" : "unsafe");
    }
    return 0;
}
