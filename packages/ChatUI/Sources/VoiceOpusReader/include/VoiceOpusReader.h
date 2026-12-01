#pragma once

typedef struct OggOpusFile VoiceOpusFile;

VoiceOpusFile *voice_opus_open(const char *path);
int voice_opus_read_stereo(VoiceOpusFile *file, float *pcm, int capacity);
void voice_opus_close(VoiceOpusFile *file);
