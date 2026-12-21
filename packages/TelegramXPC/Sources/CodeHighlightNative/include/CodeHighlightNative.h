#ifndef CODE_HIGHLIGHT_NATIVE_H
#define CODE_HIGHLIGHT_NATIVE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

uint64_t CHCreate(const uint8_t *grammar, size_t count);
void CHDestroy(uint64_t tokenizer);
int32_t CHTokenize(uint64_t tokenizer, const uint8_t *code, size_t count, const char *language, uint32_t *output, size_t maximumSpans);

#ifdef __cplusplus
}
#endif

#endif
