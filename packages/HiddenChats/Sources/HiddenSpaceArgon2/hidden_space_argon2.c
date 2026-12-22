#include "hidden_space_argon2.h"
#include "argon2.h"
#include "core.h"

int hidden_space_argon2id(uint8_t *out, uint32_t outlen,
                          const uint8_t *pwd, uint32_t pwdlen,
                          const uint8_t *salt, uint32_t saltlen,
                          const uint8_t *secret, uint32_t secretlen,
                          const uint8_t *ad, uint32_t adlen,
                          uint32_t t_cost, uint32_t m_cost, uint32_t lanes) {
    argon2_context context = {0};
    context.out = out;
    context.outlen = outlen;
    context.pwd = pwdlen > 0 ? (uint8_t *)pwd : NULL;
    context.pwdlen = pwdlen;
    context.salt = saltlen > 0 ? (uint8_t *)salt : NULL;
    context.saltlen = saltlen;
    context.secret = secretlen > 0 ? (uint8_t *)secret : NULL;
    context.secretlen = secretlen;
    context.ad = adlen > 0 ? (uint8_t *)ad : NULL;
    context.adlen = adlen;
    context.t_cost = t_cost;
    context.m_cost = m_cost;
    context.lanes = lanes;
    context.threads = 1;
    context.version = ARGON2_VERSION_13;
    context.allocate_cbk = NULL;
    context.free_cbk = NULL;
    context.flags = ARGON2_DEFAULT_FLAGS;
    return argon2_ctx(&context, Argon2_id);
}

void hidden_space_wipe(void *bytes, size_t count) {
    secure_wipe_memory(bytes, count);
}
