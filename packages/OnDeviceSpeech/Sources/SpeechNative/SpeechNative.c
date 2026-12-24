#ifndef _WIN32
#include "SpeechNative.h"

#include <stdio.h>
#include <zlib.h>

bool telegram_speech_unpack(const char *source, const char *destination, size_t maximum_size) {
    gzFile input = gzopen(source, "rb");
    if (input == NULL) {
        return false;
    }
    FILE *output = fopen(destination, "wbx");
    if (output == NULL) {
        gzclose(input);
        return false;
    }

    unsigned char buffer[65536];
    size_t total = 0;
    bool valid = true;
    int count;
    while ((count = gzread(input, buffer, sizeof(buffer))) > 0) {
        if ((size_t)count > maximum_size - total ||
            fwrite(buffer, 1, (size_t)count, output) != (size_t)count) {
            valid = false;
            break;
        }
        total += (size_t)count;
    }
    int read_status = gzclose(input);
    int write_status = fclose(output);
    valid = valid && count == 0 && read_status == Z_OK && write_status == 0 && total > 0;
    if (!valid) {
        remove(destination);
    }
    return valid;
}
#endif
