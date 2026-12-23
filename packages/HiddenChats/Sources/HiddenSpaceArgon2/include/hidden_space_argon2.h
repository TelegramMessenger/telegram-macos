#ifndef HIDDEN_SPACE_ARGON2_H
#define HIDDEN_SPACE_ARGON2_H

#include <stddef.h>
#include <stdint.h>

int hidden_space_argon2id(uint8_t *out, uint32_t outlen,
                          const uint8_t *pwd, uint32_t pwdlen,
                          const uint8_t *salt, uint32_t saltlen,
                          const uint8_t *secret, uint32_t secretlen,
                          const uint8_t *ad, uint32_t adlen,
                          uint32_t t_cost, uint32_t m_cost, uint32_t lanes);

void hidden_space_wipe(void *bytes, size_t count);

#endif
