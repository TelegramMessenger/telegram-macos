#ifndef FUZZ_DRIVER_H
#define FUZZ_DRIVER_H
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef int (*FuzzTarget)(const uint8_t *data, size_t size);
int FuzzMain(int argc, char **argv, FuzzTarget target);

#ifdef __cplusplus
}
#endif
#endif
