cmake_minimum_required(VERSION 3.22)
project(osmium_mac_engine LANGUAGES C CXX OBJCXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_INSTALL_NAME_DIR "@rpath")

get_filename_component(REPO "${CMAKE_CURRENT_SOURCE_DIR}/../../.." ABSOLUTE)
set(MOBILE "${REPO}/mobile/android/app/src/main/cpp")
set(MBEDTLS "${REPO}/mobile/third_party/mbedtls")
if(NOT EXISTS "${MBEDTLS}/CMakeLists.txt")
    message(FATAL_ERROR "Run git submodule update --init --recursive from the repository root")
endif()

set(ENABLE_TESTING OFF CACHE BOOL "" FORCE)
set(ENABLE_PROGRAMS OFF CACHE BOOL "" FORCE)
set(USE_SHARED_MBEDTLS_LIBRARY OFF CACHE BOOL "" FORCE)
set(USE_STATIC_MBEDTLS_LIBRARY ON CACHE BOOL "" FORCE)
set(MBEDTLS_FATAL_WARNINGS OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_SHARED_LIBRARY OFF CACHE BOOL "" FORCE)
list(LENGTH CMAKE_OSX_ARCHITECTURES OSMIUM_ARCH_COUNT)
if(OSMIUM_ARCH_COUNT GREATER 1)
    # Opus selects architecture-specific sources from a single CPU family.
    set(OPUS_DISABLE_INTRINSICS ON)
endif()
add_subdirectory("${MBEDTLS}" mbedtls EXCLUDE_FROM_ALL)
add_subdirectory("${REPO}/native/deps/opus" opus EXCLUDE_FROM_ALL)

add_library(osmium_mac_engine SHARED
    AppleVideoDecoder.mm
    AppleHost.mm
    "${REPO}/native/posix/PosixTerminal.cpp"
    "${REPO}/native/posix/ClipboardFile.cpp"
    "${REPO}/native/posix/LanTls.cpp"
    "${MOBILE}/MobileLan.cpp"
    "${MOBILE}/MobileCrypto.cpp"
    "${MOBILE}/MobileTransport.cpp"
    "${MOBILE}/VideoReassembler.cpp"
    "${MOBILE}/AndroidAudioEngine.cpp"
    "${MOBILE}/OsmiumMobileApi.cpp"
)
set_target_properties(osmium_mac_engine PROPERTIES CXX_VISIBILITY_PRESET hidden
    OBJCXX_STANDARD 20 OBJCXX_STANDARD_REQUIRED ON)
set_source_files_properties(AppleHost.mm AppleVideoDecoder.mm PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
target_include_directories(osmium_mac_engine PRIVATE . compat "${MOBILE}" "${REPO}/native/osmium-engine/include")
find_library(AUDIO_TOOLBOX AudioToolbox REQUIRED)
find_library(CORE_AUDIO CoreAudio REQUIRED)
find_library(CORE_FOUNDATION CoreFoundation REQUIRED)
find_library(CORE_MEDIA CoreMedia REQUIRED)
find_library(CORE_VIDEO CoreVideo REQUIRED)
find_library(CARBON Carbon REQUIRED)
find_library(VIDEO_TOOLBOX VideoToolbox REQUIRED)
find_library(CORE_GRAPHICS CoreGraphics REQUIRED)
find_library(CORE_IMAGE CoreImage REQUIRED)
find_library(FOUNDATION Foundation REQUIRED)
find_library(APP_KIT AppKit REQUIRED)
find_library(APPLICATION_SERVICES ApplicationServices REQUIRED)
find_library(IO_KIT IOKit REQUIRED)
target_link_libraries(osmium_mac_engine PRIVATE opus mbedtls mbedx509 mbedcrypto
    "${CORE_GRAPHICS}" "${CORE_IMAGE}" "${FOUNDATION}" "${APP_KIT}" "${APPLICATION_SERVICES}" "${CARBON}" "${CORE_AUDIO}" "${AUDIO_TOOLBOX}" "${CORE_FOUNDATION}" "${CORE_MEDIA}" "${CORE_VIDEO}" "${VIDEO_TOOLBOX}" "${IO_KIT}")
# ScreenCaptureKit first shipped in 12.3; keep the controller loadable on 12.0.
target_link_options(osmium_mac_engine PRIVATE "SHELL:-weak_framework ScreenCaptureKit")

add_executable(osmium_host_protocol_test EXCLUDE_FROM_ALL
    tests/HostProtocolTest.cpp
    "${MOBILE}/MobileCrypto.cpp"
    "${MOBILE}/MobileTransport.cpp")
target_include_directories(osmium_host_protocol_test PRIVATE compat "${MOBILE}" "${REPO}/native/osmium-engine/include")
target_link_libraries(osmium_host_protocol_test PRIVATE mbedcrypto)
