#pragma once

#include <stdbool.h>
#include <stddef.h>

void code_highlight_bootstrap_prepare(const char *service);
bool code_highlight_bootstrap_drop(void);
bool code_highlight_bootstrap_dropped(void);
size_t code_highlight_bootstrap_report(char *buffer, size_t capacity);
