#pragma once

#include <stdint.h>

void client_main_queue_watch(void (*_Nonnull signal)(void));
void client_main_queue_drain(void);
int32_t client_protect(const uint8_t *_Nonnull data, int32_t count, uint8_t *_Nonnull result, int32_t capacity);
int32_t client_unprotect(const uint8_t *_Nonnull data, int32_t count, uint8_t *_Nonnull result, int32_t capacity);
