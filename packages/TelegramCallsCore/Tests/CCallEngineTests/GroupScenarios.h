#pragma once

#include "BroadcastParts.h"
#include "GroupServer.h"

#include "call_engine.h"

#include <chrono>
#include <cmath>
#include <deque>
#include <numbers>
#include <thread>

namespace group_scenarios {

using Clock = std::chrono::steady_clock;

struct Member {
    CallEngineID group = 0;
    CallEngineID conference = 0;
    double tone = 0;
    bool usesReferenceEngine = false;
    bool joinsServer = true;
    bool isMuted = false;
    uint32_t source = 0;
    bool isConnected = false;
    bool isStopped = false;
    std::string payload;
    size_t sent = 0;
    std::map<uint32_t, float> loudest;
    std::map<uint32_t, size_t> tapped;
    std::deque<int16_t> heard;

    double strength(double frequency) const {
        constexpr size_t count = 24000;
        if (heard.size() < count) {
            return 0;
        }
        double real = 0, imaginary = 0;
        for (size_t index = 0; index < count; index++) {
            const double angle = 2 * std::numbers::pi * frequency * static_cast<double>(index) / 48000;
            real += heard[heard.size() - count + index] * std::cos(angle);
            imaginary += heard[heard.size() - count + index] * std::sin(angle);
        }
        return 2 * std::hypot(real, imaginary) / count;
    }
};

class Room {
public:
    explicit Room(std::vector<bool> engines, bool isConference = false, std::vector<CallEngineID> cameras = {}) {
        call_engine_set_wake([](CallEngineID) {});
        std::string last;
        for (size_t index = 0; index < engines.size(); index++) {
            Member member;
            member.tone = 440 * static_cast<double>(index + 1);
            member.usesReferenceEngine = engines[index];
            if (isConference) {
                member.conference = call_engine_conference(call_engine_make_key(), user(index));
                last = fromServer(make(member.conference, last.empty() ? CallEngineConferenceFirstBlock : CallEngineConferenceJoinBlock, last));
                for (const auto &earlier : members) {
                    isBroken |= !apply(earlier.conference, last, false);
                }
                isBroken |= !apply(member.conference, last, false);
            }
            CallEngineGroupOptions options = {};
            options.conference = member.conference;
            options.video = CallEngineGroupVideoCamera;
            options.audio = CallEngineAudioExternal;
            options.isAudioProcessed = true;
            options.isConference = isConference;
            options.isEncrypted = isConference;
            options.usesReferenceEngine = member.usesReferenceEngine;
            member.group = call_engine_group(options);
            members.push_back(std::move(member));
        }
        shareVerification();
        for (size_t index = 0; index < members.size(); index++) {
            const Member &member = members[index];
            isBroken |= !call_engine_start(member.group, index < cameras.size() ? cameras[index] : 0);
            call_engine_set_muted(member.group, false);
            call_engine_tap_audio(member.group, true);
            call_engine_group_request_join(member.group);
        }
    }

    ~Room() {
        for (const auto &member : members) {
            call_engine_close(member.group);
            call_engine_close(member.conference);
        }
    }

    template <typename Done>
    bool run(double seconds, Done isDone) {
        const auto end = Clock::now() + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(seconds));
        auto next = Clock::now();
        while (Clock::now() < end) {
            for (size_t index = 0; index < members.size(); index++) {
                step(index);
            }
            if (isDone()) {
                return true;
            }
            next += std::chrono::milliseconds(10);
            std::this_thread::sleep_until(next);
        }
        return false;
    }

    void forgetSound() {
        for (auto &member : members) {
            member.heard.clear();
        }
    }

    bool allHearEachOther() const {
        for (const auto &listener : members) {
            for (const auto &speaker : members) {
                if (&listener != &speaker && listener.strength(speaker.tone) < 1500) {
                    return false;
                }
            }
        }
        return true;
    }

    std::string describe() const {
        std::string text;
        for (const auto &member : members) {
            text += member.isConnected ? "connected" : "not connected";
            for (const auto &speaker : members) {
                text += " " + std::to_string(static_cast<int>(member.strength(speaker.tone)));
            }
            text += "; ";
        }
        return text;
    }

    static int64_t user(size_t index) { return 1000 + static_cast<int64_t>(index); }

    static std::string made(size_t count) {
        std::string bytes(count, 0);
        bytes.resize(call_engine_copy_made(reinterpret_cast<uint8_t *>(bytes.data()), bytes.size()));
        return bytes;
    }

    static std::string make(CallEngineID conference, CallEngineConferenceData kind, const std::string &block = {}) {
        return made(call_engine_conference_make(conference, kind, reinterpret_cast<const uint8_t *>(block.data()), block.size()));
    }

    static bool apply(CallEngineID conference, const std::string &block, bool isBroadcast) {
        return call_engine_conference_apply(conference, reinterpret_cast<const uint8_t *>(block.data()), block.size(), isBroadcast);
    }

    static std::string fromServer(std::string block) {
        for (size_t index = 0; index < std::min<size_t>(4, block.size()) && ++block[index] == 0; index++) {}
        return block;
    }

    void shareVerification() {
        for (bool isBusy = true; isBusy;) {
            isBusy = false;
            for (const auto &sender : members) {
                for (std::string block; !(block = make(sender.conference, CallEngineConferenceOutgoing)).empty(); isBusy = true) {
                    for (const auto &receiver : members) {
                        apply(receiver.conference, fromServer(block), true);
                    }
                }
            }
        }
    }

    std::vector<Member> members;
    GroupServer server;
    bool isBroken = false;

private:
    void step(size_t index) {
        Member &member = members[index];
        CallEngineEvent event;
        while (call_engine_next_event(member.group, &event)) {
            std::vector<CallEngineVoice> voices(event.voiceCount);
            call_engine_event_voices(member.group, voices.data(), voices.size());
            switch (event.kind) {
                case CallEngineEventJoinPayload: {
                    if (!member.joinsServer) {
                        break;
                    }
                    std::string payload(event.byteCount, 0);
                    call_engine_event_bytes(member.group, reinterpret_cast<uint8_t *>(payload.data()), payload.size());
                    member.source = event.source;
                    member.payload = payload;
                    call_engine_group_set_connected(member.group, true);
                    call_engine_group_join(member.group, server.join(static_cast<int>(index), payload, !member.usesReferenceEngine).c_str());
                    break;
                }
                case CallEngineEventConnected: member.isConnected = true; break;
                case CallEngineEventConnecting: member.isConnected = false; break;
                case CallEngineEventStopped: member.isStopped = true; break;
                case CallEngineEventVoices:
                    for (const auto &voice : voices) {
                        member.loudest[voice.source] = std::max(member.loudest[voice.source], voice.level);
                    }
                    break;
                case CallEngineEventUnknownVoices: {
                    std::vector<CallEngineMember> known;
                    for (const auto &voice : voices) {
                        for (size_t other = 0; other < members.size(); other++) {
                            if (members[other].source == voice.source) {
                                known.push_back({.user = user(other), .source = voice.source});
                            }
                        }
                    }
                    call_engine_group_identify(member.group, event.request, known.data(), known.size());
                    break;
                }
                default: break;
            }
        }
        std::array<int16_t, 4800> samples;
        for (size_t sample = 0; sample < 480; sample++) {
            samples[sample] = static_cast<int16_t>(8000 * std::sin(2 * std::numbers::pi * member.tone * static_cast<double>(member.sent + sample) / 48000));
        }
        call_engine_push_captured(member.group, samples.data(), 480);
        member.sent += 480;
        const size_t played = call_engine_pull_played(member.group, samples.data(), samples.size());
        member.heard.insert(member.heard.end(), samples.begin(), samples.begin() + played);
        while (member.heard.size() > 48000) {
            member.heard.pop_front();
        }
        std::array<uint8_t, 960> chunk;
        for (auto next = call_engine_next_tapped(member.group, chunk.data(), chunk.size()); next.byteCount > 0; next = call_engine_next_tapped(member.group, chunk.data(), chunk.size())) {
            member.tapped[next.source] += next.byteCount / 2;
        }
    }
};

inline std::string conversation(std::vector<bool> engines, bool isConference) {
    Room room(engines, isConference);
    if (room.isBroken) {
        return "a member can't be set up";
    }
    if (!room.run(40, [&] { return room.allHearEachOther(); })) {
        return "the members don't hear each other: " + room.describe();
    }
    for (const auto &member : room.members) {
        if (member.strength(member.tone) > 300) {
            return "a member hears itself: " + room.describe();
        }
    }
    Member &first = room.members[0];
    Member &second = room.members[1];
    if (!room.run(10, [&] { return second.loudest[first.source] > 0.05f && second.tapped[first.source] > 4800; })) {
        return "the level or the tapped sound of a speaker is missing";
    }
    if (second.tapped.count(second.source) != 0 || second.tapped.count(0) != 0) {
        return "a member taps its own sound";
    }
    call_engine_group_set_volume(second.group, first.source, 0);
    if (!room.run(10, [&] { return second.strength(first.tone) < 100; })) {
        return "volume 0 leaves the speaker audible: " + room.describe();
    }
    if (room.members.size() > 2 && room.members[2].strength(first.tone) < 1500) {
        return "volume 0 also silences the speaker for others: " + room.describe();
    }
    call_engine_group_set_volume(second.group, first.source, 1);
    if (!room.run(10, [&] { return second.strength(first.tone) > 1500; })) {
        return "the volume doesn't come back: " + room.describe();
    }
    call_engine_set_muted(first.group, true);
    if (!room.run(10, [&] { return second.strength(first.tone) < 100; })) {
        return "a muted member is heard: " + room.describe();
    }
    for (const auto &member : room.members) {
        call_engine_stop(member.group);
    }
    if (!room.run(10, [&] { return std::all_of(room.members.begin(), room.members.end(), [](const Member &member) { return member.isStopped; }); })) {
        return "a member doesn't stop";
    }
    return {};
}

inline std::string strangers() {
    Room room({false, true, false}, true);
    if (!room.run(40, [&] { return room.allHearEachOther(); })) {
        return "the members don't hear each other: " + room.describe();
    }
    const std::string emoji = Room::make(room.members[0].conference, CallEngineConferenceEmoji);
    if (emoji.empty() || Room::make(room.members[2].conference, CallEngineConferenceEmoji) != emoji) {
        return "the members see different emoji";
    }
    const auto send = [&](size_t from, size_t to) {
        const std::string text = "message";
        const auto sealed = Room::made(call_engine_conference_encrypt(room.members[from].conference, 2, reinterpret_cast<const uint8_t *>(text.data()), text.size(), 0));
        const auto opened = Room::made(call_engine_conference_decrypt(room.members[to].conference, Room::user(from), reinterpret_cast<const uint8_t *>(sealed.data()), sealed.size()));
        return !sealed.empty() && sealed.find(text) == std::string::npos && opened == text;
    };
    if (!send(0, 2)) {
        return "a message can't be read";
    }
    const int64_t removed = Room::user(2);
    const auto block = Room::fromServer(Room::made(call_engine_conference_make_removal(room.members[0].conference, &removed, 1)));
    if (block.empty() || !Room::apply(room.members[0].conference, block, false) || !Room::apply(room.members[1].conference, block, false)) {
        return "a member can't be removed";
    }
    std::array<CallEngineMember, 8> left;
    if (call_engine_conference_members(room.members[1].conference, left.data(), left.size()) != 2) {
        return "a removed member still belongs to the call";
    }
    if (!room.run(20, [&] { return room.members[2].strength(room.members[0].tone) < 100 && room.members[0].strength(room.members[2].tone) < 100; })) {
        return "a removed member still hears or is heard: " + room.describe();
    }
    if (send(0, 2) || !send(0, 1)) {
        return "a removed member still reads messages";
    }
    if (room.members[1].strength(room.members[0].tone) < 1500 || room.members[0].strength(room.members[1].tone) < 1500) {
        return "the others stop hearing each other: " + room.describe();
    }
    return {};
}

inline const uint8_t *data(const std::string &bytes) {
    return reinterpret_cast<const uint8_t *>(bytes.data());
}

inline std::string describe(const std::string &part) {
    return Room::made(call_engine_broadcast_describe_sound(data(part), part.size()));
}

inline std::string listener(bool usesReferenceEngine) {
    using broadcast_parts::Speaker;
    Room room({usesReferenceEngine});
    Member &member = room.members[0];
    member.joinsServer = false;
    const std::vector<Speaker> speakers = {{101, 440}, {102, 1320}, {103, 1760}};
    if (describe(broadcast_parts::sound(speakers, 0)) != "1000 1 one 3 two") {
        return "a part is described as " + describe(broadcast_parts::sound(speakers, 0));
    }
    call_engine_broadcast_set_playing(member.group, true);
    const double start = call_engine_broadcast_now() + 0.3;
    for (int64_t second = 0; second < 4; second++) {
        const auto part = broadcast_parts::sound(speakers, static_cast<size_t>(second));
        call_engine_broadcast_add_sound(member.group, second * 1000, data(part), part.size());
        call_engine_broadcast_play(member.group, second * 1000, start + static_cast<double>(second), 0);
    }
    const auto hears = [&](size_t speaker) { return member.strength(speakers[speaker].tone) > 1500; };
    if (!room.run(5, [&] { return hears(0) && hears(1) && hears(2); })) {
        return "the broadcast isn't heard: " + std::to_string(member.strength(440)) + " " + std::to_string(member.strength(1320)) + " " + std::to_string(member.strength(1760));
    }
    if (!room.run(3, [&] { return member.loudest[101] > 0.05f && member.loudest[103] > 0.05f; })) {
        return "the levels of the broadcast are missing";
    }
    call_engine_group_set_volume(member.group, 102, 0);
    if (!room.run(2, [&] { return member.strength(1320) < 100 && hears(0); })) {
        return "volume 0 leaves the speaker audible";
    }
    call_engine_broadcast_set_playing(member.group, false);
    if (!room.run(3, [&] { return member.strength(440) < 100 && member.strength(1760) < 100; })) {
        return "a stopped broadcast is still heard";
    }
    return {};
}

inline std::string reconnection(bool usesReferenceEngine) {
    Room room({usesReferenceEngine, false});
    Member &member = room.members[0];
    const Member &other = room.members[1];
    if (!room.run(40, [&] { return room.allHearEachOther(); })) {
        return "the members don't hear each other: " + room.describe();
    }
    for (int round = 0; round < 2; round++) {
        call_engine_set_muted(member.group, round == 1);
        room.server.leave(0);
        if (!room.run(30, [&] { return !member.isConnected; })) {
            return "a lost connection isn't noticed";
        }
        call_engine_group_set_connected(member.group, false);
        call_engine_group_request_join(member.group);
        const bool isBack = room.run(30, [&] { return member.isConnected; });
        room.forgetSound();
        if (!isBack || !room.run(30, [&] { return member.strength(other.tone) > 1500 && (round == 1 || other.strength(member.tone) > 1500); })) {
            return "a member isn't back after round " + std::to_string(round) + ": " + room.describe();
        }
    }
    if (!room.run(10, [&] { return other.heard.size() >= 24000 && other.strength(member.tone) < 100; })) {
        return "a muted member is heard after it reconnects: " + room.describe();
    }
    call_engine_set_muted(member.group, false);
    if (!room.run(10, [&] { return room.allHearEachOther(); })) {
        return "a member stays silent after it reconnects: " + room.describe();
    }
    return {};
}

inline std::string promotion(bool usesReferenceEngine) {
    using broadcast_parts::Speaker;
    Room room({usesReferenceEngine, false});
    Member &member = room.members[0];
    member.joinsServer = false;
    const Speaker speaker = {101, 1320};
    call_engine_broadcast_set_playing(member.group, true);
    const double start = call_engine_broadcast_now() + 0.3;
    int64_t second = 0;
    const auto feed = [&] {
        for (; start + static_cast<double>(second) < call_engine_broadcast_now() + 2; second++) {
            const auto part = broadcast_parts::sound({speaker}, static_cast<size_t>(second));
            call_engine_broadcast_add_sound(member.group, second * 1000, data(part), part.size());
            call_engine_broadcast_play(member.group, second * 1000, start + static_cast<double>(second), 0);
        }
    };
    if (!room.run(5, [&] { feed(); return member.strength(speaker.tone) > 1500; })) {
        return "the broadcast isn't heard";
    }
    member.joinsServer = true;
    call_engine_group_set_connected(member.group, false);
    call_engine_group_request_join(member.group);
    bool isInterrupted = false;
    if (!room.run(20, [&] {
        feed();
        isInterrupted |= member.strength(speaker.tone) < 1000;
        return member.isConnected;
    })) {
        return "a listener doesn't join as a speaker";
    }
    if (isInterrupted) {
        return "the broadcast stops before the listener is a speaker";
    }
    call_engine_broadcast_set_playing(member.group, false);
    if (!room.run(20, [&] { return room.allHearEachOther() && member.strength(speaker.tone) < 100; })) {
        return "a listener that became a speaker isn't in the call: " + room.describe() + std::to_string(member.strength(speaker.tone));
    }
    return {};
}

inline std::string earlyExits() {
    for (int round = 0; round < 12; round++) {
        Room room({round % 2 == 0, round % 4 < 2});
        room.run(0.02 * round, [] { return false; });
        for (const auto &member : room.members) {
            call_engine_stop(member.group);
            call_engine_group_request_join(member.group);
            call_engine_group_set_connected(member.group, true);
            call_engine_set_muted(member.group, true);
            call_engine_broadcast_set_playing(member.group, true);
        }
        if (!room.run(10, [&] { return room.members[0].isStopped && room.members[1].isStopped; })) {
            return "a member that leaves early doesn't stop in round " + std::to_string(round);
        }
    }
    return {};
}

inline std::string badParts() {
    using broadcast_parts::Speaker;
    const std::vector<Speaker> speakers = {{101, 440}};
    const auto good = broadcast_parts::sound(speakers, 0);
    std::string many;
    broadcast_parts::appendNumber(many, 1, 4);
    broadcast_parts::appendNumber(many, 0x40000000, 4);
    many.append(24, 1);
    std::string crowd;
    broadcast_parts::appendNumber(crowd, 1, 4);
    broadcast_parts::appendNumber(crowd, 4000, 4);
    for (uint32_t source = 0; source < 4000; source++) {
        broadcast_parts::appendNumber(crowd, source % 100, 4);
        broadcast_parts::appendNumber(crowd, 0, 4);
        broadcast_parts::appendNumber(crowd, source + 1, 4);
    }
    Room room({false});
    const CallEngineID group = room.members[0].group;
    room.members[0].joinsServer = false;
    call_engine_broadcast_set_playing(group, true);
    int64_t timestamp = 0;
    const auto feed = [&](const std::string &part) {
        describe(part);
        call_engine_broadcast_add_sound(group, timestamp, data(part), part.size());
        call_engine_broadcast_add_video(group, "one", timestamp, data(part), part.size());
        call_engine_broadcast_play(group, timestamp, call_engine_broadcast_now(), 0);
        timestamp += 1000;
    };
    if (describe({}).size() + describe("OggS").size() + describe(std::string(1000, 'x')).size() != 0) {
        return "bytes that are no sound are described";
    }
    if (describe(broadcast_parts::sound(speakers, 0, many)) != "0 1 one 3 two") {
        return "a map that is longer than its bytes is read";
    }
    if (!describe(broadcast_parts::sound(speakers, 0, {}, std::string(300, 'e'), 1)).empty()) {
        return "an endless endpoint is read";
    }
    if (describe(broadcast_parts::sound(speakers, 0, {}, "one two three", 5)) != "1000") {
        return "endpoints that don't match the mask are read";
    }
    feed(broadcast_parts::sound(speakers, 0, many));
    feed(broadcast_parts::sound(speakers, 0, crowd));
    feed(broadcast_parts::sound(speakers, 0, {}, "one", 1, 20));
    for (size_t length = 0; length < good.size(); length += 97) {
        feed(good.substr(0, length));
    }
    uint32_t random = 1;
    for (int round = 0; round < 200; round++) {
        auto broken = round % 2 == 0 ? good : broadcast_parts::video(good, "one");
        for (int change = 0; change < 8; change++) {
            random = random * 1664525 + 1013904223;
            broken[(random >> 8) % broken.size()] = static_cast<char>(random);
        }
        feed(broken);
    }
    size_t start = 0, length = 0;
    const auto video = broadcast_parts::video("slice", "one", 90);
    if (!call_engine_broadcast_find_slice(data(video), video.size(), &start, &length) || video.substr(start, length) != "slice") {
        return "the slice of a part isn't found";
    }
    for (size_t size = 0; size + 5 <= video.size(); size++) {
        if (call_engine_broadcast_find_slice(data(video), size, &start, &length)) {
            return "a cut part has a slice";
        }
    }
    room.run(1, [] { return false; });
    return {};
}

}
