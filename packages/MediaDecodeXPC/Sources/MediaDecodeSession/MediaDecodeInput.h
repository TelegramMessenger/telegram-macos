#ifndef MEDIA_DECODE_INPUT_H
#define MEDIA_DECODE_INPUT_H
#include "MediaDecodeSession.h"
#include <libavutil/dict.h>

int32_t MDInputReadBytes(MDInputRead read, void *context, int64_t offset, uint8_t *bytes, int32_t count);
bool MDInputOptions(AVDictionary **options, bool webM);

#endif
