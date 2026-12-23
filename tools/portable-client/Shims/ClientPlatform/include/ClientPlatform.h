#pragma once

#include <stdbool.h>
#include <stdint.h>

void client_main_queue_watch(void (*_Nonnull signal)(void));
void client_main_queue_drain(void);
void client_output_prepare(void);
void client_time_zone_prepare(void (*_Nonnull read)(void));
bool client_instance(const char *_Nonnull folder, const char *_Nonnull message, void (*_Nonnull received)(const char *_Nonnull message));
int32_t client_protect(const uint8_t *_Nonnull data, int32_t count, uint8_t *_Nonnull result, int32_t capacity);
int32_t client_unprotect(const uint8_t *_Nonnull data, int32_t count, uint8_t *_Nonnull result, int32_t capacity);
#if defined(_WIN32)
bool client_shell_open(const uint16_t *_Nonnull target);
int64_t client_light_theme(void);
void client_theme_watch(void (*_Nonnull changed)(void));
#endif
