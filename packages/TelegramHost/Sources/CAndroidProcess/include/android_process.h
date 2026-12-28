#pragma once
#ifdef __ANDROID__
#include <stdbool.h>
bool telegram_android_install_media(void);
int telegram_android_pick_files(const char *_Nonnull folder, const char *_Nonnull types, bool multiple);
void set_program_path(const char *_Nonnull path, const char *_Nonnull name);
#endif
