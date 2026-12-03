#ifndef CODE_HIGHLIGHT_NATIVE_H
#define CODE_HIGHLIGHT_NATIVE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

void *CHCreate(const uint8_t *grammar, size_t count);
void CHDestroy(void *handle);
int32_t CHTokenize(void *handle, const uint8_t *code, size_t count, const char *language, uint32_t *output, size_t maximumSpans);

#ifdef __cplusplus
}
#endif

#endif
