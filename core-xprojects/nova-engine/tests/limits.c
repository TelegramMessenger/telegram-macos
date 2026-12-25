#include "nova_engine.h"

#include <assert.h>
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
    budget budget = {0, 1 << 20};
    nova_engine *engine = engine_with(limit, 0, &budget), *other = engine_with(0, 0, &budget);
    nova_result out;
    assert(nova_engine_set_out_of_memory_fatal(engine, true) == NOVA_OK);
    assert(eval(engine, "try { const kept = []; for (;;) kept.push(new Array(100).fill(0.5)); } catch (e) { 'caught' }", &out) == NOVA_OUT_OF_MEMORY);
    nova_result_free(&out);
    assert(eval(other, "const kept = []; for (let i = 0; i < 40000; i++) kept.push(new Array(100).fill(0.5)); 1", &out) == NOVA_OK);
    assert(nova_engine_memory_used(other) > limit);
    assert(nova_engine_collect_garbage(engine) == NOVA_OK);
    assert(nova_engine_memory_used(engine) > 0 && nova_engine_memory_used(engine) < limit);
    still_works(engine, &budget);
    nova_engine_free(engine);
    nova_engine_free(other);
}

static void time_ends_a_script(void) {
    budget budget = {0, 100};
    nova_engine *engine = engine_with(64u << 20, 0, &budget);
    nova_result out;
    assert(eval(engine, "for (;;) { try { for (;;); } catch (e) {} finally { continue; } }", &out) == NOVA_INTERRUPTED);
    nova_result_free(&out);
    assert(budget.polls == budget.allowed + 1);
    still_works(engine, &budget);
    nova_engine_free(engine);
}

static void stack_throws_an_error(void) {
    budget budget = {0, 1 << 20};
    nova_engine *small = engine_with(64u << 20, 256u << 10, &budget), *large = engine_with(64u << 20, 2u << 20, &budget);
    static const char deep[] = "let depth = 0; function down() { depth++; [0].forEach(down); } try { down(); } catch (e) { e instanceof RangeError ? depth : -1 }";
    nova_result one, two;
    assert(eval(small, deep, &one) == NOVA_OK && one.kind == NOVA_VALUE_NUMBER && one.number > 0);
    assert(eval(large, deep, &two) == NOVA_OK && two.kind == NOVA_VALUE_NUMBER && two.number > one.number);
    still_works(small, &budget);
    nova_engine_free(small);
    nova_engine_free(large);
}

int main(void) {
    assert(nova_embed_limits() == (NOVA_LIMIT_INTERRUPT | NOVA_LIMIT_HEAP | NOVA_LIMIT_STACK));
    assert(beside_catches_its_panic() == 42);
    memory_ends_a_script();
    time_ends_a_script();
    stack_throws_an_error();
    assert(beside_catches_its_panic() == 42);
    puts("limits ok");
    return 0;
}
