set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreadedDLL)
add_compile_definitions(_CRT_SECURE_NO_WARNINGS _USE_MATH_DEFINES)
add_compile_options(/clang:-ffile-prefix-map=${repository_loc}=. /clang:-ffile-prefix-map=${CALLS_OUTPUT}=. /utf-8 "$<$<COMPILE_LANGUAGE:CXX>:/EHsc>")

list(FILTER webrtc_cpp_sources EXCLUDE REGEX "/ifaddrs[-_a-z]*\\.cc$")
file(GLOB platform_sources
    ${webrtc_loc}/modules/audio_device/win/*.cc
    ${webrtc_loc}/modules/desktop_capture/*_win.cc
    ${webrtc_loc}/modules/desktop_capture/win/*.cc
    ${webrtc_loc}/modules/video_capture/windows/*.cc
    ${webrtc_loc}/rtc_base/win/*.cc
)
list(FILTER platform_sources EXCLUDE REGEX "_unittest\\.cc$|/screen_drawer_win\\.cc$|/wgc_[a-z_]+\\.cc$")
list(APPEND platform_sources
    ${webrtc_loc}/api/task_queue/default_task_queue_factory_win.cc
    ${webrtc_loc}/modules/desktop_capture/frame_texture.cc
    ${webrtc_loc}/rtc_base/task_queue_win.cc
    ${webrtc_loc}/rtc_base/win32.cc
    ${deps_loc}/abseil-cpp/absl/synchronization/internal/win32_waiter.cc
    ${deps_loc}/abseil-cpp/absl/time/internal/cctz/src/time_zone_name_win.cc
)

set(platform_definitions WEBRTC_WIN HAVE_WINSOCK2_H NOMINMAX UNICODE WIN32_LEAN_AND_MEAN _UNICODE _WIN32_WINNT=0x0A00)
set(platform_options -w /clang:-fno-strict-aliasing /Zc:__cplusplus)
set(contract_option /clang:-ffp-contract=fast)
set(platform_libraries
    zlibstatic advapi32 avrt bcrypt crypt32 d3d11 dmoguids dwmapi dxgi gdi32 iphlpapi msdmo ole32 oleaut32
    psapi secur32 setupapi shcore shell32 strmiids user32 userenv version winmm wmcodecdspuuid ws2_32
)
set(engine_link_options /Brepro /OPT:REF)
set(parts_options -w /Zc:__cplusplus)
set(parts_libraries bcrypt user32 winmm ws2_32)
set(parts_link_options /Brepro /OPT:REF)
