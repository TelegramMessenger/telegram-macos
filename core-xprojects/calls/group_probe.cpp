#include "GroupScenarios.h"

#include <iostream>

int main() {
    using namespace group_scenarios;
    int failures = 0;
    const auto expect = [&](const char *name, const std::string &problem) {
        if (!problem.empty()) {
            std::cerr << name << ": " << problem << std::endl;
            failures++;
        }
    };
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
        std::cout << "group calls, conference calls and broadcasts work through libcall_engine.so" << std::endl;
    }
    call_engine_prepare_to_quit();
    std::cout.flush();
    std::_Exit(failures == 0 ? 0 : 1);
}
