#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/XShm.h>
#include <X11/extensions/XTest.h>
#include <X11/extensions/Xcomposite.h>
#include <X11/extensions/Xdamage.h>
#include <X11/extensions/Xfixes.h>
#include <X11/extensions/Xrandr.h>
#include <dlfcn.h>

namespace {

decltype(&XOpenDisplay) openDisplay;
@POINTERS@
template <typename Function>
bool load(void *library, const char *name, Function &pointer) {
    pointer = library ? reinterpret_cast<Function>(dlsym(library, name)) : nullptr;
    return pointer != nullptr;
}

bool loadLibraries() {
@LIBRARIES@
    return load(libX11, "XOpenDisplay", openDisplay) &&
        @LOADS@;
}

int ignoreError(Display *, XErrorEvent *) {
    return 0;
}

bool start() {
    if (!loadLibraries()) {
        return false;
    }
    const auto current = XSetErrorHandler(nullptr);
    if (current == XSetErrorHandler(current)) {
        XSetErrorHandler(ignoreError);
    }
    return true;
}

}

extern "C" {

Display *XOpenDisplay(const char *name) {
    static const bool started = start();
    return started ? openDisplay(name) : nullptr;
}

@FUNCTIONS@
}
