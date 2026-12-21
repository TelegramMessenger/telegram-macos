#include "CodeHighlightBootstrap.h"
#include <mach/mach.h>
#include <servers/bootstrap.h>
#include <dispatch/dispatch.h>
#include <xpc/xpc.h>
#include <os/log.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#if __has_feature(objc_arc)
#define code_highlight_bootstrap_XPC_RELEASE(value) ((void)(value))
#define code_highlight_bootstrap_DISPATCH_RELEASE(value) ((void)(value))
#else
#define code_highlight_bootstrap_XPC_RELEASE(value) xpc_release(value)
#define code_highlight_bootstrap_DISPATCH_RELEASE(value) dispatch_release(value)
#endif

static int code_highlight_bootstrap_state = 0;
static unsigned code_highlight_bootstrap_released = 0;
static int code_highlight_bootstrap_remaining = -1;
static int code_highlight_bootstrap_registered = 0;
static natural_t code_highlight_bootstrap_object = 0;
static char code_highlight_bootstrap_service[64] = "";
static dispatch_once_t code_highlight_bootstrap_once;

#if DEBUG
static const char *const code_highlight_bootstrap_names[] = {
    "com.apple.pasteboard.1",
    "com.apple.coreservices.launchservicesd",
    "com.apple.windowserver.active",
    "com.apple.dock.server",
    "com.apple.tccd",
    "com.apple.CARenderServer",
    "com.apple.lsd.mapdb",
    "com.apple.coreservices.quarantine-resolver",
    "com.apple.fonts",
    "com.apple.cfprefsd.agent",
    "com.apple.logd",
};
enum { code_highlight_bootstrap_nameCount = sizeof(code_highlight_bootstrap_names) / sizeof(code_highlight_bootstrap_names[0]) };
static kern_return_t code_highlight_bootstrap_before[code_highlight_bootstrap_nameCount];
static int code_highlight_bootstrap_xpcBefore = -1;
#endif

static int code_highlight_bootstrap_countObject(natural_t object, mach_port_name_t *found) {
    ipc_info_space_t info;
    ipc_info_name_array_t table = NULL;
    mach_msg_type_number_t count = 0;
    ipc_info_tree_name_array_t tree = NULL;
    mach_msg_type_number_t treeCount = 0;
    if (mach_port_space_info(mach_task_self(), &info, &table, &count, &tree, &treeCount) != KERN_SUCCESS) return -1;
    int matches = 0;
    for (mach_msg_type_number_t index = 0; index < count; index++) {
        if (object != 0 && table[index].iin_object == object && (table[index].iin_type & MACH_PORT_TYPE_PORT_RIGHTS)) {
            matches += 1;
            if (found) *found = table[index].iin_name;
        }
    }
    if (table) vm_deallocate(mach_task_self(), (vm_address_t)table, count * sizeof(*table));
    if (tree) vm_deallocate(mach_task_self(), (vm_address_t)tree, treeCount * sizeof(*tree));
    return matches;
}

static natural_t code_highlight_bootstrap_objectOf(mach_port_name_t name) {
    ipc_info_space_t info;
    ipc_info_name_array_t table = NULL;
    mach_msg_type_number_t count = 0;
    ipc_info_tree_name_array_t tree = NULL;
    mach_msg_type_number_t treeCount = 0;
    natural_t object = 0;
    if (!MACH_PORT_VALID(name) || mach_port_space_info(mach_task_self(), &info, &table, &count, &tree, &treeCount) != KERN_SUCCESS) return 0;
    for (mach_msg_type_number_t index = 0; index < count; index++) {
        if (table[index].iin_name == name) object = table[index].iin_object;
    }
    if (table) vm_deallocate(mach_task_self(), (vm_address_t)table, count * sizeof(*table));
    if (tree) vm_deallocate(mach_task_self(), (vm_address_t)tree, treeCount * sizeof(*tree));
    return object;
}

static unsigned code_highlight_bootstrap_releaseName(mach_port_name_t name) {
    if (!MACH_PORT_VALID(name)) return 0;
    unsigned released = 0;
    mach_port_right_t rights[2] = { MACH_PORT_RIGHT_SEND, MACH_PORT_RIGHT_DEAD_NAME };
    for (int index = 0; index < 2; index++) {
        mach_port_urefs_t refs = 0;
        if (mach_port_get_refs(mach_task_self(), name, rights[index], &refs) == KERN_SUCCESS && refs > 0 &&
            mach_port_mod_refs(mach_task_self(), name, rights[index], -(mach_port_delta_t)refs) == KERN_SUCCESS) {
            released += refs;
        }
    }
    return released;
}

#if DEBUG
static int code_highlight_bootstrap_xpcProbe(const char *name) {
    dispatch_queue_t queue = dispatch_queue_create("org.telegram.bootstrap.probe", DISPATCH_QUEUE_SERIAL);
    xpc_connection_t connection = xpc_connection_create_mach_service(name, queue, 0);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block int result = 0;
    xpc_connection_set_event_handler(connection, ^(xpc_object_t event) { (void)event; });
    xpc_connection_resume(connection);
    xpc_object_t message = xpc_dictionary_create(NULL, NULL, 0);
    xpc_connection_send_message_with_reply(connection, message, queue, ^(xpc_object_t reply) {
        __atomic_store_n(&result, reply == XPC_ERROR_CONNECTION_INVALID ? 1 : reply == XPC_ERROR_CONNECTION_INTERRUPTED ? 2 : 3, __ATOMIC_RELEASE);
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
    xpc_connection_cancel(connection);
    code_highlight_bootstrap_XPC_RELEASE(message);
    code_highlight_bootstrap_XPC_RELEASE(connection);
    code_highlight_bootstrap_DISPATCH_RELEASE(queue);
    return __atomic_load_n(&result, __ATOMIC_ACQUIRE);
}

static kern_return_t code_highlight_bootstrap_lookUp(const char *name) {
    mach_port_t port = MACH_PORT_NULL;
    kern_return_t result = bootstrap_look_up(bootstrap_port, name, &port);
    if (MACH_PORT_VALID(port)) mach_port_deallocate(mach_task_self(), port);
    return result;
}

#endif

static void code_highlight_bootstrap_perform(void *context) {
    (void)context;
    mach_port_t task = mach_task_self();
#if DEBUG
    for (int index = 0; index < code_highlight_bootstrap_nameCount; index++) code_highlight_bootstrap_before[index] = code_highlight_bootstrap_lookUp(code_highlight_bootstrap_names[index]);
    code_highlight_bootstrap_xpcBefore = code_highlight_bootstrap_xpcProbe("com.apple.coreservices.launchservicesd");
#endif
    mach_port_t special = MACH_PORT_NULL;
    task_get_special_port(task, TASK_BOOTSTRAP_PORT, &special);
    mach_port_t global = bootstrap_port;
    natural_t object = code_highlight_bootstrap_objectOf(MACH_PORT_VALID(special) ? special : global);
    mach_port_array_t registered = NULL;
    mach_msg_type_number_t registeredCount = 0;
    if (mach_ports_lookup(task, &registered, &registeredCount) == KERN_SUCCESS) {
        bool holdsBootstrap = false;
        for (mach_msg_type_number_t index = 0; index < registeredCount; index++) {
            mach_port_t port = registered[index];
            if (!MACH_PORT_VALID(port)) continue;
            if (port == special || port == global || (object != 0 && code_highlight_bootstrap_objectOf(port) == object)) holdsBootstrap = true;
            mach_port_deallocate(task, port);
        }
        if (registered) vm_deallocate(task, (vm_address_t)registered, registeredCount * sizeof(*registered));
        if (holdsBootstrap) {
            mach_ports_register(task, NULL, 0);
            code_highlight_bootstrap_registered = 1;
        }
    }
    kern_return_t cleared = task_set_special_port(task, TASK_BOOTSTRAP_PORT, MACH_PORT_NULL);
    bootstrap_port = MACH_PORT_NULL;
    unsigned released = code_highlight_bootstrap_releaseName(special);
    if (global != special) released += code_highlight_bootstrap_releaseName(global);
    for (int pass = 0; pass < 4 && object != 0; pass++) {
        mach_port_name_t found = MACH_PORT_NULL;
        if (code_highlight_bootstrap_countObject(object, &found) <= 0 || !MACH_PORT_VALID(found)) break;
        released += code_highlight_bootstrap_releaseName(found);
    }
    mach_port_t check = MACH_PORT_NULL;
    task_get_special_port(task, TASK_BOOTSTRAP_PORT, &check);
    registered = NULL;
    registeredCount = 0;
    bool registeredClear = true;
    if (mach_ports_lookup(task, &registered, &registeredCount) == KERN_SUCCESS) {
        for (mach_msg_type_number_t index = 0; index < registeredCount; index++) {
            if (MACH_PORT_VALID(registered[index])) {
                if (object != 0 && code_highlight_bootstrap_objectOf(registered[index]) == object) registeredClear = false;
                mach_port_deallocate(task, registered[index]);
            }
        }
        if (registered) vm_deallocate(task, (vm_address_t)registered, registeredCount * sizeof(*registered));
    }
    int remaining = object != 0 ? code_highlight_bootstrap_countObject(object, NULL) : 0;
    code_highlight_bootstrap_object = object;
    code_highlight_bootstrap_released = released;
    code_highlight_bootstrap_remaining = remaining;
    bool dropped = cleared == KERN_SUCCESS && check == MACH_PORT_NULL && remaining == 0 && registeredClear;
    if (MACH_PORT_VALID(check)) mach_port_deallocate(task, check);
    __atomic_store_n(&code_highlight_bootstrap_state, dropped ? 1 : -1, __ATOMIC_RELEASE);
    os_log(OS_LOG_DEFAULT, "%{public}s: bootstrap dropped=%d released=%u remaining=%d registered=%d", code_highlight_bootstrap_service, dropped ? 1 : 0, released, remaining, code_highlight_bootstrap_registered);
}

void code_highlight_bootstrap_prepare(const char *service) {
    strlcpy(code_highlight_bootstrap_service, service ? service : "", sizeof(code_highlight_bootstrap_service));
    os_log_info(OS_LOG_DEFAULT, "%{public}s: warmed up before dropping bootstrap", code_highlight_bootstrap_service);
}

bool code_highlight_bootstrap_drop(void) {
    dispatch_once_f(&code_highlight_bootstrap_once, NULL, code_highlight_bootstrap_perform);
    return __atomic_load_n(&code_highlight_bootstrap_state, __ATOMIC_ACQUIRE) == 1;
}

bool code_highlight_bootstrap_dropped(void) {
    return __atomic_load_n(&code_highlight_bootstrap_state, __ATOMIC_ACQUIRE) == 1;
}

size_t code_highlight_bootstrap_report(char *buffer, size_t capacity) {
    if (!buffer || capacity == 0) return 0;
    buffer[0] = 0;
#if DEBUG
    mach_port_t special = MACH_PORT_NULL;
    task_get_special_port(mach_task_self(), TASK_BOOTSTRAP_PORT, &special);
    int remaining = code_highlight_bootstrap_object != 0 ? code_highlight_bootstrap_countObject(code_highlight_bootstrap_object, NULL) : -1;
    size_t length = (size_t)snprintf(buffer, capacity, "{\"pid\":%d,\"dropped\":%s,\"state\":%d,\"special_null\":%s,\"global_null\":%s,\"released\":%u,\"remaining\":%d,\"registered_cleared\":%d,\"object_known\":%s,\"xpc_before\":%d,\"xpc_after\":%d,\"lookups\":{",
        getpid(), code_highlight_bootstrap_dropped() ? "true" : "false", __atomic_load_n(&code_highlight_bootstrap_state, __ATOMIC_ACQUIRE), special == MACH_PORT_NULL ? "true" : "false", bootstrap_port == MACH_PORT_NULL ? "true" : "false",
        code_highlight_bootstrap_released, remaining, code_highlight_bootstrap_registered, code_highlight_bootstrap_object != 0 ? "true" : "false", code_highlight_bootstrap_xpcBefore, code_highlight_bootstrap_dropped() ? code_highlight_bootstrap_xpcProbe("com.apple.coreservices.launchservicesd") : -1);
    if (MACH_PORT_VALID(special)) mach_port_deallocate(mach_task_self(), special);
    for (int index = 0; index < code_highlight_bootstrap_nameCount && length < capacity; index++) {
        kern_return_t after = code_highlight_bootstrap_lookUp(code_highlight_bootstrap_names[index]);
        length += (size_t)snprintf(buffer + length, capacity - length, "%s\"%s\":[%d,%d]", index ? "," : "", code_highlight_bootstrap_names[index], code_highlight_bootstrap_before[index], after);
    }
    if (length < capacity) length += (size_t)snprintf(buffer + length, capacity - length, "}}");
    return length < capacity ? length : capacity - 1;
#else
    return (size_t)snprintf(buffer, capacity, "{\"dropped\":%s}", code_highlight_bootstrap_dropped() ? "true" : "false");
#endif
}
