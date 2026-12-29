add_compile_options(-ffile-prefix-map=${repository_loc}=. -ffile-prefix-map=${CALLS_OUTPUT}=.)

file(GLOB platform_sources
    ${webrtc_loc}/modules/audio_device/linux/*.cc
    ${webrtc_loc}/modules/desktop_capture/*_linux.cc
    ${webrtc_loc}/modules/desktop_capture/linux/wayland/*.cc
    ${webrtc_loc}/modules/desktop_capture/linux/x11/*.cc
    ${webrtc_loc}/modules/portal/*.cc
    ${webrtc_loc}/modules/video_capture/linux/*.cc
)
list(FILTER platform_sources EXCLUDE REGEX "_unittest\\.cc$|/screen_drawer_linux\\.cc$")
list(APPEND platform_sources
    ${webrtc_loc}/api/task_queue/default_task_queue_factory_stdlib.cc
    ${webrtc_loc}/rtc_base/task_queue_stdlib.cc
    ${sources_loc}/generated/modules/portal/pipewire_stubs.cc
    ${sources_loc}/generated/x11_stubs.cc
)

find_package(PkgConfig REQUIRED)
pkg_check_modules(LINKED REQUIRED gio-unix-2.0 gbm libdrm)
pkg_check_modules(SYSTEM REQUIRED alsa libpulse libpipewire-0.3 egl gl x11 xcomposite xdamage xext xfixes xrandr xtst)
list(APPEND SYSTEM_INCLUDE_DIRS ${LINKED_INCLUDE_DIRS})

set(platform_definitions
    WEBRTC_POSIX
    WEBRTC_LINUX
    HAVE_NETINET_IN_H
    WEBRTC_ENABLE_LINUX_ALSA
    WEBRTC_ENABLE_LINUX_PULSE
    WEBRTC_USE_GIO
    WEBRTC_USE_PIPEWIRE
    WEBRTC_USE_X11
)
set(platform_private_definitions WEBRTC_DLOPEN_PIPEWIRE)
file(GLOB audio_device_sources ${webrtc_loc}/modules/audio_device/linux/*.cc)
set_source_files_properties(${webrtc_loc}/modules/audio_device/audio_device_impl.cc ${audio_device_sources} PROPERTIES COMPILE_OPTIONS -UWEBRTC_USE_X11)
set(platform_options -w -fno-strict-aliasing -fvisibility=hidden -fvisibility-inlines-hidden)
set(contract_option -ffp-contract=fast)
list(TRANSFORM LINKED_LIBRARY_DIRS PREPEND "-L" OUTPUT_VARIABLE platform_link_options)
list(PREPEND platform_link_options "-L${CALLS_OUTPUT}/lib")
add_library(calls_link_paths INTERFACE)
target_link_options(calls_link_paths INTERFACE ${platform_link_options})
set(platform_libraries calls_link_paths gio-2.0 gobject-2.0 glib-2.0 gbm drm z)
set(engine_link_options -Wl,-Bsymbolic -Wl,-z,defs -Wl,-s -Wl,--gc-sections -Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/call_engine.map)
set(parts_options -fvisibility=hidden)
set(parts_libraries z m)
set(parts_link_options -Wl,-Bsymbolic -Wl,-z,defs -Wl,-s -Wl,--gc-sections -Wl,--exclude-libs,ALL)
