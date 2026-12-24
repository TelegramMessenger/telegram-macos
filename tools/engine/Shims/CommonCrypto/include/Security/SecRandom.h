#pragma once

#include <stddef.h>
#include <stdint.h>

#define kSecRandomDefault ((const void *)0)

int32_t SecRandomCopyBytes(const void *source, ptrdiff_t count, void *data);
