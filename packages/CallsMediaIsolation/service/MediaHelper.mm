#if CALLS_REMOTE_VIDEO_SERVICE
void runRemoteVideoService();
int main() { runRemoteVideoService(); }
#else
#include "CallsHelperSession.hpp"
#include "CallsVideoHelperSession.hpp"
#import <Foundation/Foundation.h>
#import <Security/SecTask.h>
#include <xpc/xpc.h>
#include <sys/mman.h>
#include <pwd.h>
#include <dirent.h>
#include <unistd.h>
#include <memory>

#if !defined(CALLS_ISOLATION_LAB) || CALLS_ISOLATION_LAB != 1
#error CALLS_ISOLATION_LAB must be enabled for this laboratory service
#endif

using namespace calls::media;

static bool sandboxVerified() {
    SecTaskRef task = SecTaskCreateFromSelf(nullptr);
    if (!task) return false;
    CFTypeRef value = SecTaskCopyValueForEntitlement(task, CFSTR("com.apple.security.app-sandbox"), nullptr);
    bool entitlement = value && CFEqual(value, kCFBooleanTrue);
    if (value) CFRelease(value);
    CFRelease(task);
    if (!entitlement || !getenv("APP_SANDBOX_CONTAINER_ID")) return false;
    passwd *entry = getpwuid(getuid());
    if (!entry) return false;
    DIR *home = opendir(entry->pw_dir);
    if (home) {
        closedir(home);
        return false;
    }
    return errno == EPERM || errno == EACCES;
}

static bool verifiedSandbox = false;

struct ConnectionState {
    void *mapping = nullptr;
    size_t mappingSize = 0;
    uint64_t generation = 0;
    std::unique_ptr<calls::isolation::HelperSession> decoder;
    std::unique_ptr<calls::isolation::VideoHelperSession> videoDecoder;
    I420Surface video;
    ~ConnectionState() {
        decoder.reset();
        videoDecoder.reset();
        if (mapping) munmap(mapping, mappingSize);
    }
};

static bool process(ConnectionState &state, xpc_object_t request, xpc_object_t reply) {
    const char *operation = xpc_dictionary_get_string(request, "operation");
    if (!operation) return false;
    if (strcmp(operation, "attach") == 0 || strcmp(operation, "attach-video") == 0) {
        if (state.generation != 0 || !verifiedSandbox) return false;
        bool audio = strcmp(operation, "attach") == 0;
        uint64_t generation = xpc_dictionary_get_uint64(request, "generation");
        if (generation == 0) return false;
        void *mapping = nullptr;
        size_t size = 0;
        if (audio) {
            xpc_object_t shared = xpc_dictionary_get_value(request, "audio");
            if (!shared || xpc_get_type(shared) != XPC_TYPE_SHMEM) return false;
            size = xpc_shmem_map(shared, &mapping);
            size_t maximum = (sizeof(SharedAudioRing) + getpagesize() - 1) / getpagesize() * getpagesize();
            if (!mapping || size < sizeof(SharedAudioRing) || size > maximum) {
                if (mapping) munmap(mapping, size);
                return false;
            }
        }
        mach_port_t port = xpc_dictionary_copy_mach_send(request, "video");
        I420Surface surface = I420Surface::fromMachPort(port, 64, 48);
        if (port != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), port);
        if (!surface) {
            if (mapping) munmap(mapping, size);
            return false;
        }
        state.mapping = mapping;
        state.mappingSize = size;
        state.generation = generation;
        state.video = std::move(surface);
        if (audio) {
            state.decoder = std::make_unique<calls::isolation::HelperSession>(*static_cast<SharedAudioRing *>(mapping), generation);
        } else {
            state.videoDecoder = std::make_unique<calls::isolation::VideoHelperSession>(generation, [&state](const calls_lab::VideoFrame &frame) {
                ConstPlane planes[3] = {{frame.y.data(), frame.width, frame.y.size()},
                    {frame.u.data(), (frame.width + 1) / 2, frame.u.size()},
                    {frame.v.data(), (frame.width + 1) / 2, frame.v.size()}};
                return state.video.write(planes) == TransportStatus::ok;
            });
        }
        return true;
    }
    if (state.generation == 0 || xpc_dictionary_get_uint64(request, "generation") != state.generation) return false;
    if (strcmp(operation, "decode") == 0 && state.decoder) {
        size_t size = 0;
        const auto *bytes = static_cast<const uint8_t *>(xpc_dictionary_get_data(request, "packet", &size));
        return state.decoder->decode(state.generation, xpc_dictionary_get_uint64(request, "sequence"), bytes, size);
    }
    if (strcmp(operation, "decode-video") == 0 && state.videoDecoder) {
        size_t size = 0;
        const auto *bytes = static_cast<const uint8_t *>(xpc_dictionary_get_data(request, "packet", &size));
        calls::isolation::VideoFrameInfo info;
        if (!state.videoDecoder->decode(state.generation, xpc_dictionary_get_uint64(request, "sequence"), bytes, size, info)) return false;
        xpc_dictionary_set_bool(reply, "frame_ready", info.ready);
        xpc_dictionary_set_uint64(reply, "width", info.width);
        xpc_dictionary_set_uint64(reply, "height", info.height);
        xpc_dictionary_set_uint64(reply, "timestamp", info.timestamp);
        return true;
    }
    if (strcmp(operation, "video-probe") == 0) {
        uint8_t y[64 * 48], u[32 * 24], v[32 * 24];
        for (size_t i = 0; i < sizeof(y); ++i) y[i] = static_cast<uint8_t>(i);
        for (size_t i = 0; i < sizeof(u); ++i) { u[i] = static_cast<uint8_t>(i * 3); v[i] = static_cast<uint8_t>(i * 7); }
        ConstPlane planes[3] = {{y, 64, sizeof(y)}, {u, 32, sizeof(u)}, {v, 32, sizeof(v)}};
        return state.video.write(planes) == TransportStatus::ok;
    }
    if (strcmp(operation, "crash-probe") == 0) _exit(86);
    return false;
}

static void handleConnection(xpc_connection_t connection) {
        auto state = std::make_shared<ConnectionState>();
        xpc_connection_set_event_handler(connection, ^(xpc_object_t event) {
            if (xpc_get_type(event) != XPC_TYPE_DICTIONARY) return;
            xpc_object_t reply = xpc_dictionary_create_reply(event);
            if (!reply) return;
            bool ok = process(*state, event, reply);
            xpc_dictionary_set_bool(reply, "ok", ok);
            xpc_dictionary_set_bool(reply, "sandbox_verified", verifiedSandbox);
            xpc_dictionary_set_uint64(reply, "generation", state->generation);
            xpc_dictionary_set_uint64(reply, "pid", getpid());
            xpc_connection_send_message(connection, reply);
        });
        xpc_connection_resume(connection);
}

int main() {
    verifiedSandbox = sandboxVerified();
    if (!verifiedSandbox) return 78;
    xpc_main(handleConnection);
}

#endif
