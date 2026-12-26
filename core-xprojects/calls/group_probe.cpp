#include "GroupScenarios.h"

#include <iostream>

static std::string silence(bool usesReferenceEngine) {
    group_scenarios::Room room({usesReferenceEngine, usesReferenceEngine});
    if (!room.run(20, [&] { return room.members[0].isConnected && room.members[1].isConnected; })) {
        return "not connected";
    }
    room.run(2, [] { return false; });
    return room.members[0].strength(room.members[1].tone) + room.members[1].strength(room.members[0].tone) < 30 ? "" : room.describe();
}

int main() {
    using namespace group_scenarios;
    int failures = 0;
    const auto expect = [&](const char *name, const std::string &problem) {
        if (!problem.empty()) {
            std::cerr << name << ": " << problem << std::endl;
            failures++;
        }
    };
    expect("nobody answers for the decoders of the custom engine", silence(false));
    expect("nobody answers for the decoders of the reference engine", silence(true));
    call_engine_decode_here();
    expect("custom engines", conversation({false, false, false}, false));
    expect("reference engines", conversation({true, true, true}, false));
    expect("both engines", conversation({true, false}, false));
    expect("conference", conversation({true, false, true}, true));
    expect("removed member", strangers());
    expect("reconnecting with the custom engine", reconnection(false));
    expect("reconnecting with the reference engine", reconnection(true));
    expect("a listener becomes a speaker with the custom engine", promotion(false));
    expect("a listener becomes a speaker with the reference engine", promotion(true));
    expect("leaving while joining", earlyExits());
    expect("broadcast with the custom engine", listener(false));
    expect("broadcast with the reference engine", listener(true));
    expect("broken broadcasts", badBroadcasts());
    if (failures == 0) {
        std::cout << "group calls, conference calls and broadcasts work through call_engine" << std::endl;
    }
    call_engine_prepare_to_quit();
    std::cout.flush();
    std::_Exit(failures == 0 ? 0 : 1);
}
