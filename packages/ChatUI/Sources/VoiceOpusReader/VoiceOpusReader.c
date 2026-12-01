#include "VoiceOpusReader.h"

extern VoiceOpusFile *op_open_file(const char *path, int *error);
extern int op_read_float_stereo(VoiceOpusFile *file, float *pcm, int capacity);
extern void op_free(VoiceOpusFile *file);

VoiceOpusFile *voice_opus_open(const char *path) {
    int error;
    return op_open_file(path, &error);
}

int voice_opus_read_stereo(VoiceOpusFile *file, float *pcm, int capacity) {
    return op_read_float_stereo(file, pcm, capacity);
}

void voice_opus_close(VoiceOpusFile *file) {
    op_free(file);
}
