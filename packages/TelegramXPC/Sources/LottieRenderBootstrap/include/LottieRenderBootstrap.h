#pragma once

#include <stdbool.h>
#include <stddef.h>

void lottie_render_bootstrap_prepare(const char *service);
bool lottie_render_bootstrap_drop(void);
bool lottie_render_bootstrap_dropped(void);
size_t lottie_render_bootstrap_report(char *buffer, size_t capacity);
