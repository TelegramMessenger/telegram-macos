#include "../files.c"

int main(int argc, char *argv[])
{
    if (argc > 2 && strcmp(argv[1], "--parents") == 0) {
        int root = open(argv[2], O_RDONLY | O_DIRECTORY);
        for (int index = 3; index < argc; index++) {
            bool missing = false;
            int folder = deltaParentFolder(root, argv[index], &missing);
            printf("%s\t%s\n", argv[index], folder >= 0 || missing ? "folders" : "not-folders");
            if (folder >= 0) {
                close(folder);
            }
        }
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
    return 2;
}
