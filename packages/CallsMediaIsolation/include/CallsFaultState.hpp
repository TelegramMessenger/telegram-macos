#pragma once

#include <atomic>

namespace calls {

class FaultState {
public:
    void submit() { value()->store(1, std::memory_order_release); }
    bool begin() { int expected = 1; return value()->compare_exchange_strong(expected, 2); }
    void complete() { int expected = 2; value()->compare_exchange_strong(expected, 3); }
    bool active() const { return value()->load(std::memory_order_acquire) == 2; }
    void disconnect() { int expected = 2; value()->compare_exchange_strong(expected, 6); }
    void fault() { int expected = 2; value()->compare_exchange_strong(expected, 5); }
    bool cancel() { int expected = 1; value()->compare_exchange_strong(expected, 4); return expected == 5; }
protected:
    ~FaultState() = default;
    virtual std::atomic<int> *value() const = 0;
};

}
