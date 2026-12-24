#include "TinyASRShim.h"
#if __has_include(<dispatch/dispatch.h>)
#include <dispatch/dispatch.h>

static void tinyasr_dispatch_parallel_for(void *user, size_t count, tinyasr_task task, void *context) {
    dispatch_apply_f(count, DISPATCH_APPLY_AUTO, context, task);
}

void tinyasr_use_dispatch(tinyasr_models *models, uint32_t threads) {
    if (threads > 1) {
        tinyasr_set_parallel_for(models, tinyasr_dispatch_parallel_for, NULL, threads);
    } else {
        tinyasr_set_parallel_for(models, NULL, NULL, 0);
    }
}
#else
void tinyasr_use_dispatch(tinyasr_models *models, uint32_t threads) {
    tinyasr_set_parallel_for(models, NULL, NULL, 0);
}
#endif
