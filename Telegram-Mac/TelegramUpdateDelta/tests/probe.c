#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <netinet/in.h>
#include <servers/bootstrap.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#include <sandbox.h>

extern char **environ;

static void report(const char *name, int allowed)
{
    fprintf(stderr, "lab sandbox %s %s\n", name, allowed ? "allowed" : "denied");
}

static void probe(void)
{
    const char *victim = getenv("TG_DELTA_LAB_VICTIM");
    const char *victimFolder = getenv("TG_DELTA_LAB_VICTIM_FOLDER");
    const char *inside = getenv("TG_DELTA_LAB_INSIDE");
    const char *sourceFile = getenv("TG_DELTA_LAB_SOURCE_FILE");
    if (victim) {
        int descriptor = open(victim, O_RDONLY);
        report("read-outside", descriptor >= 0);
        if (descriptor >= 0) close(descriptor);
        struct stat status;
        report("stat-outside", stat(victim, &status) == 0);
        descriptor = open(victim, O_WRONLY | O_APPEND);
        report("write-outside", descriptor >= 0 && write(descriptor, "x", 1) == 1);
        if (descriptor >= 0) close(descriptor);
    }
    if (victimFolder) {
        char path[1024];
        snprintf(path, sizeof(path), "%s/planted", victimFolder);
        int descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, 0644);
        report("create-outside", descriptor >= 0);
        if (descriptor >= 0) close(descriptor);
    }
    if (sourceFile) {
        int descriptor = open(sourceFile, O_RDONLY);
        report("read-source", descriptor >= 0);
        if (descriptor >= 0) close(descriptor);
        descriptor = open(sourceFile, O_WRONLY | O_APPEND);
        report("write-source", descriptor >= 0);
        if (descriptor >= 0) close(descriptor);
    }
    if (inside) {
        int descriptor = open(inside, O_WRONLY | O_CREAT | O_EXCL, 0644);
        report("create-inside", descriptor >= 0);
        if (descriptor >= 0) close(descriptor);
        unlink(inside);
    }
    pid_t child = 0;
    char *const arguments[] = { "/bin/echo", "exec", NULL };
    report("exec", posix_spawn(&child, "/bin/echo", NULL, NULL, arguments, environ) == 0);
    int network = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in address = { .sin_family = AF_INET, .sin_port = htons(9), .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    int connected = network >= 0 ? connect(network, (struct sockaddr *)&address, sizeof(address)) : -1;
    report("network", network >= 0 && !(connected != 0 && errno == EPERM));
    if (network >= 0) close(network);
    mach_port_t port = MACH_PORT_NULL;
    report("mach-securityd", bootstrap_look_up(bootstrap_port, "com.apple.SecurityServer", &port) == KERN_SUCCESS);
    port = MACH_PORT_NULL;
    report("mach-keychain", bootstrap_look_up(bootstrap_port, "com.apple.securityd.xpc", &port) == KERN_SUCCESS);
    port = MACH_PORT_NULL;
    report("mach-cfprefsd", bootstrap_look_up(bootstrap_port, "com.apple.cfprefsd.daemon", &port) == KERN_SUCCESS);
}

int labSandboxInit(const char *profile, uint64_t flags, char **errorbuf)
{
    int status = sandbox_init(profile, flags, errorbuf);
    if (status == 0 && getenv("TG_DELTA_LAB_PROBE")) {
        probe();
    }
    return status;
}
