#include "call_conference.h"
#include "call_session.h"

#include "td/e2e/e2e_api.h"

#include <algorithm>
#include <cstring>

namespace call_engine {

namespace {

namespace api = tde2e_api;

template <typename T>
std::optional<T> result(api::Result<T> &&value) {
    return value.is_ok() ? std::optional<T>(std::move(value.value())) : std::nullopt;
}

std::optional<api::CallParticipant> participant(int64_t key, int64_t user) {
    const auto publicKey = result(api::key_to_public_key(key));
    const auto keyID = publicKey ? result(api::key_from_public_key(*publicKey)) : std::nullopt;
    return keyID ? std::optional<api::CallParticipant>({user, *keyID, 3}) : std::nullopt;
}

std::string_view view(const uint8_t *bytes, size_t count) {
    return {reinterpret_cast<const char *>(bytes), count};
}

}

Conference::~Conference() {
    if (_call) {
        api::call_destroy(*_call);
    }
}

std::optional<int64_t> Conference::call() const {
    std::lock_guard<std::mutex> lock(_mutex);
    return _call;
}

bool Conference::apply(std::string_view block, bool isBroadcast) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (isBroadcast) {
        return _call && api::call_receive_inbound_message(*_call, block).is_ok();
    }
    if (_call) {
        return api::call_apply_block(*_call, block).is_ok();
    }
    _call = result(api::call_create(_user, _key, block));
    return _call.has_value();
}

std::vector<CallEngineMember> Conference::members() const {
    std::vector<CallEngineMember> members;
    const auto id = call();
    if (const auto state = id ? result(api::call_get_state(*id)) : std::nullopt) {
        for (const auto &participant : state->participants) {
            members.push_back({.user = participant.user_id, .key = participant.public_key_id});
        }
    }
    return members;
}

std::optional<std::string> Conference::make(CallEngineConferenceData kind, std::string_view block) {
    switch (kind) {
        case CallEngineConferenceFirstBlock:
        case CallEngineConferenceJoinBlock: {
            const auto self = participant(_key, _user);
            if (!self) {
                return std::nullopt;
            }
            return kind == CallEngineConferenceFirstBlock ? result(api::call_create_zero_block(_key, {.participants = {*self}})) : result(api::call_create_self_add_block(_key, block, *self));
        }
        case CallEngineConferenceOutgoing: {
            std::lock_guard<std::mutex> lock(_mutex);
            if (auto pulled = _call ? result(api::call_pull_outbound_messages(*_call)) : std::nullopt) {
                std::move(pulled->begin(), pulled->end(), std::back_inserter(_outgoing));
            }
            if (_outgoing.empty()) {
                return std::nullopt;
            }
            auto next = std::move(_outgoing.front());
            _outgoing.erase(_outgoing.begin());
            return next;
        }
        case CallEngineConferenceEmoji: {
            const auto id = call();
            const auto state = id ? result(api::call_get_verification_state(*id)) : std::nullopt;
            return state ? state->emoji_hash : std::nullopt;
        }
    }
    return std::nullopt;
}

std::optional<std::string> Conference::makeRemoval(const std::vector<int64_t> &users) const {
    const auto id = call();
    auto state = id ? result(api::call_get_state(*id)) : std::nullopt;
    if (!state) {
        return std::nullopt;
    }
    for (const auto user : users) {
        const auto found = std::find_if(state->participants.begin(), state->participants.end(), [user](const auto &participant) { return participant.user_id == user; });
        if (found != state->participants.end()) {
            state->participants.erase(found);
        }
    }
    return result(api::call_create_change_state_block(*id, *state));
}

std::optional<std::string> Conference::encrypt(int32_t channel, std::string_view message, size_t plainPrefix) const {
    const auto id = call();
    return id && plainPrefix <= message.size() ? result(api::call_encrypt(*id, channel, message, plainPrefix)) : std::nullopt;
}

std::optional<std::string> Conference::decrypt(int64_t user, std::string_view message) const {
    const auto id = call();
    return id ? result(api::call_decrypt(*id, user, 0, message)) : std::nullopt;
}

}

using namespace call_engine;

extern "C" {

int64_t call_engine_make_key(void) {
    return result(api::key_generate_private_key()).value_or(0);
}

size_t call_engine_public_key(int64_t key, uint8_t *bytes, size_t capacity) {
    const auto publicKey = result(api::key_to_public_key(key));
    if (!publicKey || publicKey->size() > capacity) {
        return 0;
    }
    memcpy(bytes, publicKey->data(), publicKey->size());
    return publicKey->size();
}

CallEngineID call_engine_conference(int64_t key, int64_t user) {
    const CallEngineID id = makeID();
    registry<Conference>().add(id, std::make_shared<Conference>(key, user));
    return id;
}

bool call_engine_conference_apply(CallEngineID conference, const uint8_t *block, size_t count, bool isBroadcast) {
    auto found = registry<Conference>().find(conference);
    return found && found->apply(view(block, count), isBroadcast);
}

size_t call_engine_conference_members(CallEngineID conference, CallEngineMember *members, size_t capacity) {
    auto found = registry<Conference>().find(conference);
    const auto known = found ? found->members() : std::vector<CallEngineMember>();
    std::copy_n(known.begin(), std::min(known.size(), capacity), members);
    return known.size();
}

size_t call_engine_conference_make(CallEngineID conference, CallEngineConferenceData kind, const uint8_t *block, size_t count) {
    auto found = registry<Conference>().find(conference);
    return keepMade(found ? found->make(kind, view(block, count)) : std::nullopt);
}

size_t call_engine_conference_make_removal(CallEngineID conference, const int64_t *users, size_t count) {
    auto found = registry<Conference>().find(conference);
    return keepMade(found ? found->makeRemoval({users, users + count}) : std::nullopt);
}

size_t call_engine_conference_encrypt(CallEngineID conference, int32_t channel, const uint8_t *message, size_t count, size_t plainPrefix) {
    auto found = registry<Conference>().find(conference);
    return keepMade(found ? found->encrypt(channel, view(message, count), plainPrefix) : std::nullopt);
}

size_t call_engine_conference_decrypt(CallEngineID conference, int64_t user, const uint8_t *message, size_t count) {
    auto found = registry<Conference>().find(conference);
    return keepMade(found ? found->decrypt(user, view(message, count)) : std::nullopt);
}

}
