#pragma once

#include <stdbool.h>
#include <stddef.h>

void helper_bootstrap_prepare(const char *service, bool probes);
bool helper_bootstrap_drop(void);
bool helper_bootstrap_dropped(void);
size_t helper_bootstrap_report(char *buffer, size_t capacity);
