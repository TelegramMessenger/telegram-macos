#import <XCTest/XCTest.h>

#include "call_objects.h"

#include "Tests/SocksServer.h"

#include <dlfcn.h>
#include <netdb.h>

#include <map>
#include <set>

using namespace call_engine;

static std::mutex reachedMutex;
static std::set<std::string> reached;

static void noteReached(const std::string &address) {
    std::lock_guard<std::mutex> lock(reachedMutex);
    reached.insert(address);
}

static void noteReached(const sockaddr *address) {
    if (address != nullptr && address->sa_family == AF_INET) {
        const auto *known = reinterpret_cast<const sockaddr_in *>(address);
        noteReached((known->sin_addr.s_addr == htonl(INADDR_LOOPBACK) ? "here:" : "away:") + std::to_string(ntohs(known->sin_port)));
    } else if (address != nullptr && address->sa_family == AF_INET6) {
        noteReached("away:" + std::to_string(ntohs(reinterpret_cast<const sockaddr_in6 *>(address)->sin6_port)));
    }
}

extern "C" int connect(int socket, const sockaddr *address, socklen_t size) {
    static const auto next = reinterpret_cast<int (*)(int, const sockaddr *, socklen_t)>(dlsym(RTLD_NEXT, "connect"));
    noteReached(address);
    return next(socket, address, size);
}

extern "C" ssize_t sendto(int socket, const void *bytes, size_t count, int flags, const sockaddr *address, socklen_t size) {
    static const auto next = reinterpret_cast<ssize_t (*)(int, const void *, size_t, int, const sockaddr *, socklen_t)>(dlsym(RTLD_NEXT, "sendto"));
    noteReached(address);
    return next(socket, bytes, count, flags, address, size);
}

extern "C" int getaddrinfo(const char *host, const char *service, const addrinfo *hints, addrinfo **result) {
    static const auto next = reinterpret_cast<int (*)(const char *, const char *, const addrinfo *, addrinfo **)>(dlsym(RTLD_NEXT, "getaddrinfo"));
    noteReached(std::string("name:") + (host ? host : ""));
    return next(host, service, hints, result);
}

class RelayServer final : public LocalServer {
public:
    RelayServer() { start(); }
    ~RelayServer() override { stop(); }

    std::atomic<int> passed{0};

private:
    void serve(int client) override {
        Bytes head, packet, own;
        if (!read(client, head, 4) || head != Bytes(4, 0xee)) {
            return;
        }
        while (read(client, head, 4)) {
            const size_t size = head[0] | head[1] << 8 | head[2] << 16 | size_t(head[3]) << 24;
            if (size < 20 || size > 65536 || !read(client, packet, size)) {
                break;
            }
            const Bytes tag(packet.begin(), packet.begin() + 16);
            std::lock_guard<std::mutex> lock(_mutex);
            if (size == 20) {
                own = tag;
                _clients[own] = client;
            } else if (const auto other = _clients.find(tag); other != _clients.end()) {
                passed++;
                write(other->second, head.data(), head.size());
                write(other->second, packet.data(), packet.size());
            }
        }
        std::lock_guard<std::mutex> lock(_mutex);
        _clients.erase(own);
    }

    std::map<Bytes, int> _clients;
};

struct TwoCalls {
    CallEngineID calls[2];
    bool isConnected[2] = {};
    bool isFailed[2] = {};

    TwoCalls(const std::string &version, uint16_t proxy, const char *password) {
        const std::vector<uint8_t> key(256, 7);
        for (int side = 0; side < 2; side++) {
            calls[side] = call_engine_call({.maxLayer = 92, .audio = CallEngineAudioExternal, .isAudioProcessed = true, .isOutgoing = side == 0, .allowsP2P = true});
            call_engine_set_text(calls[side], CallEngineTextVersion, version.c_str());
            call_engine_set_key(calls[side], key.data(), key.size());
            call_engine_add_server(calls[side], {.reflector = 1, .port = 599, .isTurn = true}, "203.0.113.5", "reflector", "000102030405060708090a0b0c0d0e0f");
            call_engine_add_server(calls[side], {.port = 3478, .isTurn = true}, "turn.example", "user", "password");
            call_engine_add_server(calls[side], {.port = 3478}, "stun.example", "", "");
            call_engine_set_proxy(calls[side], "127.0.0.1", proxy, "user", password);
        }
        for (const auto call : calls) {
            call_engine_start(call, 0);
            call_engine_set_muted(call, false);
        }
    }

    ~TwoCalls() {
        for (const auto call : calls) {
            call_engine_close(call);
        }
    }

    bool wait(double seconds, const std::function<bool()> &isDone) {
        const std::vector<int16_t> sound(480, 100);
        for (int round = 0; round < seconds * 100; round++) {
            for (int side = 0; side < 2; side++) {
                CallEngineEvent event;
                while (call_engine_next_event(calls[side], &event)) {
                    std::vector<uint8_t> bytes(event.byteCount);
                    if (event.kind == CallEngineEventSignaling && call_engine_event_bytes(calls[side], bytes.data(), bytes.size()) > 0) {
                        call_engine_receive_signaling(calls[1 - side], bytes.data(), bytes.size());
                    }
                    isConnected[side] |= event.kind == CallEngineEventConnected;
                    isFailed[side] |= event.kind == CallEngineEventFailed;
                }
                call_engine_push_captured(calls[side], sound.data(), sound.size());
            }
            if (isDone()) {
                return true;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
        return false;
    }
};

@interface CallProxyTests : XCTestCase
@end

@implementation CallProxyTests

- (void)setUp {
    call_engine_set_wake([](CallEngineID) {});
    std::lock_guard<std::mutex> lock(reachedMutex);
    reached.clear();
}

- (void)checkOnlyReached:(uint16_t)proxy relay:(uint16_t)relay {
    std::lock_guard<std::mutex> lock(reachedMutex);
    for (const auto &address : reached) {
        XCTAssertTrue(address == "here:" + std::to_string(proxy) || address == "here:" + std::to_string(relay), "%s", address.c_str());
    }
}

- (void)testEveryVersionReachesItsRelaysThroughTheProxyOnly {
    for (size_t index = 0; index < call_engine_version_count(); index++) {
        const std::string version = call_engine_version(index);
        RelayServer relay;
        SocksServer proxy(relay.port, {.login = "user", .password = "secret"});
        {
            TwoCalls calls(version, proxy.port, "secret");
            XCTAssertTrue(calls.wait(15, [&] { return calls.isConnected[0] && calls.isConnected[1] && relay.passed > 200; }), "%s %d", version.c_str(), relay.passed.load());
        }
        const auto asked = proxy.asked();
        const std::set<std::string> names(asked.begin(), asked.end());
        XCTAssertTrue((names == std::set<std::string>{"1 203.0.113.5:599", "3 turn.example:3478"}), "%s", version.c_str());
        [self checkOnlyReached:proxy.port relay:relay.port];
        [self setUp];
    }
}

- (void)testACallFailsWithItsProxyAndNeverGoesAroundIt {
    for (const std::string version : {"13.0.0", "11.0.0", "14.0.0"}) {
        RelayServer relay;
        SocksServer proxy(relay.port, {.login = "user", .password = "secret"});
        {
            TwoCalls calls(version, proxy.port, "wrong");
            XCTAssertTrue(calls.wait(30, [&] { return calls.isFailed[0] && calls.isFailed[1]; }), "%s", version.c_str());
            XCTAssertFalse(calls.isConnected[0] || calls.isConnected[1], "%s", version.c_str());
        }
        XCTAssertGreaterThan(proxy.connections.load(), 0);
        XCTAssertEqual(relay.connections.load(), 0);
        [self checkOnlyReached:proxy.port relay:relay.port];
        [self setUp];
    }
}

@end
