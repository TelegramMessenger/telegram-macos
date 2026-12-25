#ifdef _WIN32
#include <process.h>
#else
#include <sys/wait.h>
#include <unistd.h>
#endif

#include <chrono>
#include <cstdlib>
#include <iostream>
#include <string>
#include <thread>
#include <vector>

#include "call_engine.h"

using std::chrono::milliseconds;
using std::chrono::steady_clock;

static bool connect(milliseconds limit) {
    call_engine_set_wake([](CallEngineID) {});
    CallEngineID calls[2];
    bool connected[2] = {};
    const std::vector<uint8_t> key(256, 7);
    for (int side = 0; side < 2; side++) {
        calls[side] = call_engine_call({.maxLayer = 92, .audio = CallEngineAudioExternal, .isAudioProcessed = true, .isOutgoing = side == 0, .allowsP2P = true});
        call_engine_set_text(calls[side], CallEngineTextVersion, "13.0.0");
        call_engine_set_key(calls[side], key.data(), key.size());
    }
    for (const auto call : calls) {
        call_engine_start(call, 0);
    }
    const auto end = steady_clock::now() + limit;
    while (steady_clock::now() < end && !(connected[0] && connected[1])) {
        for (int side = 0; side < 2; side++) {
            CallEngineEvent event;
            while (call_engine_next_event(calls[side], &event)) {
                std::vector<uint8_t> bytes(event.byteCount);
                if (event.kind == CallEngineEventSignaling && call_engine_event_bytes(calls[side], bytes.data(), bytes.size()) > 0) {
                    call_engine_receive_signaling(calls[1 - side], bytes.data(), bytes.size());
                }
                connected[side] |= event.kind == CallEngineEventConnected;
            }
        }
        std::this_thread::sleep_for(milliseconds(1));
    }
    return connected[0] && connected[1];
}

#ifdef _WIN32
static const char *program;

static bool succeeds(int (*)(int), int value) {
    const std::string limit = std::to_string(value);
    return _spawnl(_P_WAIT, program, "engine_probe", limit.c_str(), nullptr) == 0;
}
#else
static bool succeeds(int (*action)(int), int value) {
    const pid_t child = fork();
    if (child == 0) {
        const int result = action(value);
        call_engine_prepare_to_quit();
        std::exit(result);
    }
    int status = 0;
    return child > 0 && waitpid(child, &status, 0) == child && WIFEXITED(status) && WEXITSTATUS(status) == 0;
}
#endif

int main(int count, char **arguments) {
#ifdef _WIN32
    program = arguments[0];
    if (count > 1) {
        const int limit = std::atoi(arguments[1]);
        const bool isConnected = connect(milliseconds(limit));
        call_engine_prepare_to_quit();
        std::exit(limit < 60000 || isConnected ? 0 : 1);
    }
#endif
    if (!succeeds([](int limit) { return connect(milliseconds(limit)) ? 0 : 1; }, 60000)) {
        std::cerr << "two calls don't connect" << std::endl;
        return 1;
    }
    for (int moment = 0; moment < 300; moment++) {
        if (!succeeds([](int limit) { connect(milliseconds(limit)); return 0; }, moment)) {
            std::cerr << "a program that quits " << moment << " ms into a call crashes" << std::endl;
            return 1;
        }
    }
    std::cout << "call_engine connects two calls, and a program can quit during them" << std::endl;
}
