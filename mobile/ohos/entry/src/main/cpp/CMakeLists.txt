cmake_minimum_required(VERSION 3.22)
project(osmium_mobile_engine LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_C_VISIBILITY_PRESET hidden)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)
get_filename_component(MOBILE "${CMAKE_CURRENT_SOURCE_DIR}/../../../../.." ABSOLUTE)
get_filename_component(REPO "${MOBILE}/.." ABSOLUTE)
set(CLIENT "${MOBILE}/android/app/src/main/cpp")

set(ENABLE_TESTING OFF CACHE BOOL "" FORCE)
set(ENABLE_PROGRAMS OFF CACHE BOOL "" FORCE)
set(USE_SHARED_MBEDTLS_LIBRARY OFF CACHE BOOL "" FORCE)
set(USE_STATIC_MBEDTLS_LIBRARY ON CACHE BOOL "" FORCE)
set(MBEDTLS_FATAL_WARNINGS OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_SHARED_LIBRARY OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(OPUS_INSTALL_PKG_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
set(OPUS_INSTALL_CMAKE_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
add_subdirectory("${MOBILE}/third_party/mbedtls" mbedtls EXCLUDE_FROM_ALL)
add_subdirectory("${REPO}/native/deps/opus" opus EXCLUDE_FROM_ALL)

add_library(osmium_mobile_engine SHARED
    HarmonyVideoDecoder.cpp
    HarmonyAudio.cpp
    "${CLIENT}/AndroidAudioEngine.cpp"
    "${CLIENT}/MobileTransport.cpp"
    "${CLIENT}/MobileCrypto.cpp"
    "${CLIENT}/MobileLan.cpp"
    "${CLIENT}/MobileLanRoute.cpp"
    "${CLIENT}/VideoReassembler.cpp"
    "${CLIENT}/OsmiumMobileApi.cpp")
target_compile_definitions(osmium_mobile_engine PRIVATE OSMIUM_OHOS_CLIENT=1)
target_include_directories(osmium_mobile_engine PRIVATE . compat "${CLIENT}" "${REPO}/native/osmium-engine/include")
target_link_libraries(osmium_mobile_engine PRIVATE
    mbedtls mbedx509 mbedcrypto opus
    libhilog_ndk.z.so libnative_window.so libnative_media_vdec.so
    libnative_media_codecbase.so libnative_media_core.so libohaudio.so libnet_connection.so)
target_link_options(osmium_mobile_engine PRIVATE -Wl,--no-undefined -Wl,--exclude-libs,ALL)

if(CMAKE_HOST_WIN32)
    find_program(H3_PYTHON NAMES py python python3 REQUIRED)
else()
    find_program(H3_PYTHON NAMES python3 REQUIRED)
endif()
get_filename_component(H3_LLVM "${CMAKE_C_COMPILER}" DIRECTORY)
get_filename_component(H3_NDK "${H3_LLVM}/../.." ABSOLUTE)
add_custom_target(osmium_http3 ALL
    COMMAND "${CMAKE_COMMAND}" -E env "CARGO_TARGET_DIR=${CMAKE_CURRENT_BINARY_DIR}/cargo"
        "${H3_PYTHON}" "${REPO}/native/osmium-h3/build.py" ohos "${OHOS_ARCH}"
        "${CMAKE_LIBRARY_OUTPUT_DIRECTORY}/libosmium_h3.so" --ndk "${H3_NDK}"
    VERBATIM)
add_dependencies(osmium_mobile_engine osmium_http3)
