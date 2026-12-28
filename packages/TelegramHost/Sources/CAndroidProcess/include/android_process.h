#pragma once
#ifdef __ANDROID__
#include <stdbool.h>
bool telegram_android_install_media(void);
void set_program_path(const char *_Nonnull path, const char *_Nonnull name);
#endif
