#pragma once

#include "call_engine.h"

#include <mutex>
#include <optional>
#include <string>
#include <vector>

namespace call_engine {

class Conference {
public:
    Conference(int64_t key, int64_t user) : _key(key), _user(user) {}
    ~Conference();

    bool apply(std::string_view block, bool isBroadcast);
    std::vector<CallEngineMember> members() const;
    std::optional<std::string> make(CallEngineConferenceData kind, std::string_view block);
    std::optional<std::string> makeRemoval(const std::vector<int64_t> &users) const;
    std::optional<std::string> encrypt(int32_t channel, std::string_view message, size_t plainPrefix) const;
    std::optional<std::string> decrypt(int64_t user, std::string_view message) const;

private:
    std::optional<int64_t> call() const;

    const int64_t _key;
    const int64_t _user;
    mutable std::mutex _mutex;
    std::optional<int64_t> _call;
    std::vector<std::string> _outgoing;
};

}
