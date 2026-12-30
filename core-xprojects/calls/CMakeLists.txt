cmake_minimum_required(VERSION 3.25)

project(calls LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY ${CALLS_OUTPUT}/lib)

get_filename_component(repository_loc ${CMAKE_CURRENT_SOURCE_DIR}/../.. ABSOLUTE)
set(sources_loc ${CALLS_OUTPUT}/sources)
set(webrtc_loc ${sources_loc}/tg_owt/src)
set(third_party_loc ${webrtc_loc}/third_party)
set(deps_loc ${sources_loc}/tg_owt/deps)
set(tgcalls_loc ${sources_loc}/tgcalls/tgcalls)
include(${sources_loc}/tg_owt/cmake/sources.cmake)
include(${sources_loc}/tg_owt/cmake/third_party.cmake)

list(FILTER webrtc_cpp_sources EXCLUDE REGEX "/mac/|/mac_|_gcd\\.cc$|^sdk/objc/|/compute_interpolated_gain_curve\\.cc$")
list(REMOVE_ITEM third_party_sources ${third_party_loc}/fft4g/fft4g.cc)
list(TRANSFORM webrtc_cpp_sources PREPEND ${webrtc_loc}/)
list(TRANSFORM webrtc_sse_sources PREPEND ${webrtc_loc}/)
list(TRANSFORM webrtc_avx2_sources PREPEND ${webrtc_loc}/)
list(TRANSFORM webrtc_neon_sources PREPEND ${webrtc_loc}/)
if (WIN32)
    include(windows.cmake)
else()
    include(linux.cmake)
endif()

set(calls_processor ${CMAKE_SYSTEM_PROCESSOR})
if (WIN32 AND CALLS_ARCH STREQUAL "arm64")
    if (NOT CMAKE_C_COMPILER_ARCHITECTURE_ID STREQUAL "ARM64" OR NOT CMAKE_CXX_COMPILER_ARCHITECTURE_ID STREQUAL "ARM64")
        message(FATAL_ERROR "ARM64 calls require native ARM64 C and C++ compilers")
    endif()
    set(calls_processor ARM64)
endif()
if (calls_processor MATCHES "aarch64|ARM64")
    set(cpu_sources ${webrtc_neon_sources} ${third_party_arm64_sources})
    set(cpu_definitions WEBRTC_ARCH_ARM64 WEBRTC_HAS_NEON LIBYUV_NEON)
else()
    set(cpu_sources ${webrtc_sse_sources} ${webrtc_avx2_sources} ${third_party_x64_sources})
    set(cpu_definitions WEBRTC_ENABLE_AVX2)
    set_source_files_properties(${webrtc_avx2_sources} PROPERTIES COMPILE_OPTIONS "-mavx2;-mfma")
    set_source_files_properties(${third_party_sse42_sources} PROPERTIES COMPILE_OPTIONS "-msse4.2")
    set_source_files_properties(${deps_loc}/abseil-cpp/absl/random/internal/randen_hwaes.cc PROPERTIES COMPILE_OPTIONS "-maes;-msse4.1")
endif()

add_library(tg_owt STATIC ${webrtc_cpp_sources} ${platform_sources} ${cpu_sources} ${third_party_sources})
target_compile_definitions(tg_owt PUBLIC
    NDEBUG
    HAVE_SCTP
    ABSL_ALLOCATOR_NOTHROW=1
    DYNAMIC_ANNOTATIONS_ENABLED=0
    WEBRTC_ENABLE_PROTOBUF=0
    WEBRTC_APM_DEBUG_DUMP=0
    WEBRTC_USE_BUILTIN_ISAC_FLOAT
    WEBRTC_OPUS_VARIABLE_COMPLEXITY=0
    WEBRTC_OPUS_SUPPORT_120MS_PTIME=1
    WEBRTC_INCLUDE_INTERNAL_AUDIO_DEVICE
    WEBRTC_USE_H264
    WEBRTC_LIBRARY_IMPL
    WEBRTC_NON_STATIC_TRACE_EVENT_HANDLERS=1
    WEBRTC_HAVE_DCSCTP
    WEBRTC_HAVE_SCTP
    WEBRTC_WITHOUT_RUST
    HAVE_WEBRTC_VIDEO
    RTC_ENABLE_H265
    RTC_ENABLE_VP9
    RTC_DISABLE_TRACE_EVENTS
    BWE_TEST_LOGGING_COMPILE_TIME_ENABLE=0
    RTC_DAV1D_IN_INTERNAL_DECODER_FACTORY
    ${platform_definitions}
    ${cpu_definitions}
)
target_compile_definitions(tg_owt PRIVATE ${platform_private_definitions})
target_compile_options(tg_owt PUBLIC ${platform_options})
target_include_directories(tg_owt PUBLIC
    ${webrtc_loc}
    ${deps_loc}/abseil-cpp
    ${deps_loc}/libyuv
    ${deps_loc}/libyuv/third_party/libyuv/include
    ${CALLS_OUTPUT}/include
)
target_include_directories(tg_owt PRIVATE
    ${sources_loc}/generated
    ${deps_loc}/crc32c/src/include
    ${deps_loc}/libsrtp
    ${deps_loc}/libsrtp/third_party/libsrtp/include
    ${deps_loc}/libsrtp/third_party/libsrtp/crypto/include
    ${third_party_loc}/sframe
    ${third_party_loc}/sframe/src/include
)
target_include_directories(tg_owt SYSTEM PUBLIC ${SYSTEM_INCLUDE_DIRS})
target_link_libraries(tg_owt PUBLIC jpeg)
set_source_files_properties(${libsrtp_sources} PROPERTIES
    COMPILE_DEFINITIONS "HAVE_CONFIG_H=;GCM;LIBSRTP_HAVE_CRYPTEX;PACKAGE_STRING=\"\""
    INCLUDE_DIRECTORIES "${third_party_loc}/libsrtp_config;${deps_loc}/libsrtp/third_party/libsrtp"
)
set_source_files_properties(${sframe_sources} PROPERTIES COMPILE_DEFINITIONS OPENSSL_1_1)
set_source_files_properties(${libyuv_sources} PROPERTIES COMPILE_DEFINITIONS HAVE_JPEG COMPILE_OPTIONS ${contract_option})
set_source_files_properties(${webrtc_loc}/common_video/libyuv/webrtc_libyuv.cc PROPERTIES COMPILE_DEFINITIONS HAVE_LIBYUV_JPEG)

file(GLOB rnnoise_sources ${sources_loc}/rnnoise/Sources/*.c)
add_library(rnnoise STATIC ${rnnoise_sources})
target_include_directories(rnnoise PUBLIC ${sources_loc}/rnnoise/PublicHeaders)
foreach(name
    _celt_autocorr _celt_lpc celt_fir celt_iir celt_pitch_xcorr compute_band_corr compute_band_energy compute_dense
    compute_gru compute_rnn interp_band_gain opus_fft_alloc opus_fft_alloc_arch_c opus_fft_alloc_twiddles opus_fft_c
    opus_fft_free opus_fft_free_arch_c opus_fft_impl opus_ifft_c pitch_downsample pitch_filter pitch_search remove_doubling
)
    target_compile_definitions(rnnoise PRIVATE ${name}=rnnoise_${name})
endforeach()

file(GLOB tgcalls_sources
    ${tgcalls_loc}/*.cpp
    ${tgcalls_loc}/desktop_capturer/*.cpp
    ${tgcalls_loc}/group/*.cpp
    ${tgcalls_loc}/platform/tdesktop/*.cpp
    ${tgcalls_loc}/third-party/*.cpp
    ${tgcalls_loc}/utils/*.cpp
    ${tgcalls_loc}/v2/*.cpp
)
list(FILTER tgcalls_sources EXCLUDE REGEX "Test\\.cpp$")
set(engine_loc ${CMAKE_CURRENT_SOURCE_DIR}/../../packages/TelegramCallsCore/Sources/CCallEngine)
list(APPEND tgcalls_sources
    ${sources_loc}/tgcalls/macos/Sources/BroadcastAudio/BroadcastAudioClock.cpp
    ${sources_loc}/tgcalls/macos/Sources/BroadcastAudio/BroadcastAudioCore.cpp
    ${sources_loc}/tgcalls/macos/Sources/BroadcastAudio/BroadcastAudioLevels.cpp
)
set(media_loc ${repository_loc}/packages/CallsMediaIsolation)
file(GLOB media_sources ${media_loc}/audio/*.cpp ${media_loc}/channel/*.cpp ${media_loc}/remote/Proxy.cpp)
list(APPEND tgcalls_sources ${media_sources})
add_library(tgcalls STATIC ${tgcalls_sources})
target_compile_definitions(tgcalls PRIVATE TGCALLS_ENABLE_OPUS_DRED=1)
target_include_directories(tgcalls PUBLIC ${tgcalls_loc} ${sources_loc}/tgcalls ${media_loc}/include)
target_link_libraries(tgcalls PUBLIC tg_owt rnnoise)

if (NOT WIN32)
    foreach(library tg_owt rnnoise tgcalls)
        add_custom_command(TARGET ${library} POST_BUILD COMMAND ${CMAKE_OBJCOPY} --strip-unneeded $<TARGET_FILE:${library}>)
    endforeach()
endif()

set(system_libraries avformat avcodec avutil opus vpx openh264 dav1d jpeg ssl crypto ${platform_libraries})

add_executable(probe probe.cpp $<TARGET_OBJECTS:call_engine>)
set_target_properties(probe PROPERTIES LINK_LIBRARY_OVERRIDE "WHOLE_ARCHIVE,tgcalls,tg_owt")
target_link_directories(probe PRIVATE ${CALLS_OUTPUT}/lib)
target_include_directories(probe PRIVATE ${engine_loc} ${engine_loc}/include ${engine_loc}/../../Tests/CCallEngineTests)
target_link_libraries(probe PRIVATE tgcalls tde2e tdutils ${system_libraries})

file(GLOB engine_sources ${engine_loc}/*.cpp)
add_library(call_engine SHARED ${engine_sources})
target_compile_definitions(call_engine PRIVATE CALL_ENGINE_BUILD)
target_include_directories(call_engine PUBLIC ${engine_loc}/include)
target_link_directories(call_engine PRIVATE ${CALLS_OUTPUT}/lib)
target_link_libraries(call_engine PRIVATE tgcalls tde2e tdutils ${system_libraries})
target_link_options(call_engine PRIVATE ${engine_link_options})
set_target_properties(call_engine PROPERTIES ARCHIVE_OUTPUT_DIRECTORY ${CALLS_OUTPUT}/lib LIBRARY_OUTPUT_DIRECTORY ${CALLS_OUTPUT}/lib RUNTIME_OUTPUT_DIRECTORY ${CALLS_OUTPUT}/lib LINK_DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/call_engine.map)

set(parts_loc ${CMAKE_CURRENT_SOURCE_DIR}/../../packages/CallsMediaIsolation/Sources/CCallParts)
file(GLOB parts_sources ${parts_loc}/*.cpp)
add_library(call_parts SHARED ${parts_sources})
target_compile_definitions(call_parts PRIVATE CALL_PARTS_BUILD)
target_compile_options(call_parts PRIVATE ${parts_options})
target_include_directories(call_parts PRIVATE ${parts_loc}/include ${CALLS_OUTPUT}/include)
target_link_directories(call_parts PRIVATE ${CALLS_OUTPUT}/lib)
target_link_libraries(call_parts PRIVATE avformat avcodec avutil opus vpx openh264 dav1d ${parts_libraries})
target_link_options(call_parts PRIVATE ${parts_link_options})
set_target_properties(call_parts PROPERTIES ARCHIVE_OUTPUT_DIRECTORY ${CALLS_OUTPUT}/lib LIBRARY_OUTPUT_DIRECTORY ${CALLS_OUTPUT}/lib RUNTIME_OUTPUT_DIRECTORY ${CALLS_OUTPUT}/lib)

add_library(call_media SHARED ${media_loc}/Sources/CCallMedia/call_media.cpp ${media_loc}/remote/SoftwareDecoder.cpp)
target_compile_definitions(call_media PRIVATE CALL_MEDIA_BUILD)
target_include_directories(call_media PRIVATE ${media_loc}/include ${media_loc}/Sources/CCallMedia/include)
target_link_directories(call_media PRIVATE ${CALLS_OUTPUT}/lib)
target_link_libraries(call_media PRIVATE tg_owt avcodec avutil opus vpx openh264 dav1d crypto ${parts_libraries})
target_link_options(call_media PRIVATE ${parts_link_options})
set_target_properties(call_media PROPERTIES ARCHIVE_OUTPUT_DIRECTORY ${CALLS_OUTPUT}/lib LIBRARY_OUTPUT_DIRECTORY ${CALLS_OUTPUT}/lib RUNTIME_OUTPUT_DIRECTORY ${CALLS_OUTPUT}/lib)

add_executable(engine_probe engine_probe.cpp)
target_link_libraries(engine_probe PRIVATE call_engine)
add_executable(group_probe group_probe.cpp)
target_include_directories(group_probe PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../../packages/TelegramCallsCore/Tests/CCallEngineTests)
target_link_directories(group_probe PRIVATE ${CALLS_OUTPUT}/lib)
target_link_libraries(group_probe PRIVATE call_engine tgcalls ${system_libraries})
set(check_commands)
foreach(program probe engine_probe group_probe)
    list(APPEND check_commands COMMAND ${CMAKE_COMMAND} "-DEMULATOR=${CMAKE_CROSSCOMPILING_EMULATOR}" -DPROGRAM=$<TARGET_FILE:${program}> -DLIMIT=900 -P ${CMAKE_CURRENT_SOURCE_DIR}/check.cmake)
endforeach()
add_custom_target(check ${check_commands} VERBATIM)
