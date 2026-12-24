#include "modules/portal/pipewire_stubs.h"

#include <dlfcn.h>
#include <pipewire/pipewire.h>

namespace {

@POINTERS@
template <typename Function>
bool load(void *library, const char *name, Function &pointer) {
    pointer = reinterpret_cast<Function>(dlsym(library, name));
    return pointer != nullptr;
}

}

extern "C" {

@FUNCTIONS@
}

namespace modules_portal {

bool InitializeStubs(const StubPathMap &paths) {
    for (const auto &path : paths.at(kModulePipewire)) {
        if (void *library = dlopen(path.c_str(), RTLD_LAZY)) {
            return @LOADS@;
        }
    }
    return false;
}

}
