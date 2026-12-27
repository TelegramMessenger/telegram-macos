#pragma once

#include <libavcodec/avcodec.h>
#include <stdbool.h>

const AVCodec *MDHardwareDecoder(const AVCodecParameters *parameters);
void MDHardwareAttach(AVCodecContext *context, const AVCodec *codec, bool smallPool);
void MDHardwareFlush(void);
bool MDHardwareCopyBack(AVFrame *frame);
