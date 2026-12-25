#include "nova_engine.h"

#include <assert.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>

extern int beside_catches_its_panic(void);

typedef struct {
    int polls, allowed;
} budget;

static void host(void *context, uint32_t id, const nova_arg *args, size_t argc, nova_return *ret) {
    (void)context, (void)id, (void)args, (void)argc, (void)ret;
}

static bool interrupt(void *context) {
    budget *budget = context;
    return ++budget->polls > budget->allowed;
}

static int32_t eval(nova_engine *engine, const char *source, nova_result *out) {
    return nova_engine_eval(engine, (const uint8_t *)source, strlen(source), false, out);
}

static nova_engine *engine_with(size_t memory, size_t stack, budget *budget) {
    nova_result error;
    nova_engine *engine = nova_engine_new(memory, stack, host, interrupt, budget, &error);
    assert(engine != NULL);
    nova_result_free(&error);
    return engine;
}

static void still_works(nova_engine *engine, budget *budget) {
    nova_result out;
    budget->polls = 0;
    assert(eval(engine, "6 * 7", &out) == NOVA_OK && out.kind == NOVA_VALUE_NUMBER && out.number == 42);
}

static void memory_ends_a_script(void) {
    static const size_t limit = 24u << 20;
    static const char *const growing[] = {
        "try { const kept = []; for (;;) kept.push(new Array(100).fill(0.5)); } catch (e) { 'caught' }",
        "try { const kept = []; for (;;) kept.push(new Float64Array(1 << 16)); } catch (e) { 'caught' }",
        "try { const kept = []; let text = 'ab'; for (let i = 0;; i++) { text += text + i; kept.push(text.split('').join('-')); } } catch (e) { 'caught' }",
    };
    budget budget = {0, 1 << 20};
    nova_result out;
    for (size_t i = 0; i < sizeof growing / sizeof *growing; i++) {
        nova_engine *engine = engine_with(limit, 0, &budget);
        assert(nova_engine_set_out_of_memory_fatal(engine, true) == NOVA_OK);
        assert(eval(engine, growing[i], &out) == NOVA_OUT_OF_MEMORY);
        assert(nova_engine_memory_used(engine) <= 2 * limit);
        nova_result_free(&out);
        assert(nova_engine_collect_garbage(engine) == NOVA_OK);
        assert(nova_engine_memory_used(engine) > 0 && nova_engine_memory_used(engine) < limit);
        still_works(engine, &budget);
        nova_engine_free(engine);
    }
    nova_engine *other = engine_with(0, 0, &budget);
    assert(eval(other, "const kept = []; for (let i = 0; i < 40000; i++) kept.push(new Array(100).fill(0.5)); 1", &out) == NOVA_OK);
    assert(nova_engine_memory_used(other) > limit);
    nova_engine_free(other);
}

static void interrupt_ends_a_script(void) {
    budget budget = {0, 100};
    nova_engine *engine = engine_with(64u << 20, 0, &budget);
    nova_result out;
    assert(eval(engine, "for (;;) { try { for (;;); } catch (e) {} finally { continue; } }", &out) == NOVA_INTERRUPTED);
    nova_result_free(&out);
    assert(budget.polls == budget.allowed + 1);
    still_works(engine, &budget);
    nova_engine_free(engine);
}

typedef struct {
    size_t limit;
    double depth;
} descent;

static void *descend(void *context) {
    descent *descent = context;
    budget budget = {0, 1 << 20};
    nova_engine *engine = engine_with(64u << 20, descent->limit, &budget);
    nova_result out;
    assert(eval(engine, "let depth = 0; function down() { depth++; [0].forEach(down); } try { down(); } catch (e) { e instanceof RangeError ? depth : -1 }", &out) == NOVA_OK);
    assert(out.kind == NOVA_VALUE_NUMBER && out.number > 0);
    descent->depth = out.number;
    still_works(engine, &budget);
    nova_engine_free(engine);
    return NULL;
}

static double depth_on_a_stack(size_t stack, size_t limit) {
    descent descent = {limit, 0};
    pthread_attr_t attributes;
    pthread_t thread;
    assert(pthread_attr_init(&attributes) == 0 && pthread_attr_setstacksize(&attributes, stack) == 0);
    assert(pthread_create(&thread, &attributes, descend, &descent) == 0 && pthread_join(thread, NULL) == 0);
    pthread_attr_destroy(&attributes);
    return descent.depth;
}

static void stack_throws_an_error(void) {
    double small = depth_on_a_stack(512u << 10, 256u << 10);
    assert(depth_on_a_stack(4u << 20, 2u << 20) > small);
}

int main(void) {
    assert(nova_embed_limits() == (NOVA_LIMIT_INTERRUPT | NOVA_LIMIT_HEAP | NOVA_LIMIT_STACK));
    assert(beside_catches_its_panic() == 42);
    memory_ends_a_script();
    interrupt_ends_a_script();
    stack_throws_an_error();
    assert(beside_catches_its_panic() == 42);
    puts("limits ok");
    return 0;
}
