#include <stdlib.h>
#include <unistd.h>

void labAfterRead(void)
{
    if (getenv("TG_DELTA_LAB_PAUSE_AFTER_READ") == NULL) {
        return;
    }
    char byte = 'r';
    write(7, &byte, 1);
    close(7);
    read(6, &byte, 1);
    close(6);
}
