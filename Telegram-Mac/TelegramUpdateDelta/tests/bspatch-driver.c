#include <stdio.h>

int bspatch(int argc, const char * const argv[]);

int main(int argc, const char *argv[])
{
    if (argc != 4) {
        fprintf(stderr, "usage: bspatch-driver old new patch\n");
        return 2;
    }
    const char *arguments[] = { "bspatch", argv[1], argv[2], argv[3] };
    return bspatch(4, arguments) == 0 ? 0 : 1;
}
