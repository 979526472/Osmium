cmake_minimum_required(VERSION 3.22)
project(osmium_ios_engine LANGUAGES C CXX OBJCXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_OBJCXX_STANDARD 20)
set(CMAKE_OBJCXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/lib")

get_filename_component(REPO "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
set(MOBILE "${REPO}/mobile/android/app/src/main/cpp")
set(APPLE "${REPO}/mac/macos/engine")

execute_process(
    COMMAND git rev-parse --verify HEAD
    WORKING_DIRECTORY "${REPO}"
    OUTPUT_VARIABLE OSMIUM_GIT_COMMIT_HASH
    OUTPUT_STRIP_TRAILING_WHITESPACE
    ERROR_QUIET
)
if(NOT OSMIUM_GIT_COMMIT_HASH MATCHES "^[0-9a-f]+$")
    set(OSMIUM_GIT_COMMIT_HASH "")
endif()

set(ENABLE_TESTING OFF CACHE BOOL "" FORCE)
set(ENABLE_PROGRAMS OFF CACHE BOOL "" FORCE)
set(USE_SHARED_MBEDTLS_LIBRARY OFF CACHE BOOL "" FORCE)
set(USE_STATIC_MBEDTLS_LIBRARY ON CACHE BOOL "" FORCE)
set(MBEDTLS_FATAL_WARNINGS OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_SHARED_LIBRARY OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_FRAMEWORK OFF CACHE BOOL "" FORCE)
list(LENGTH CMAKE_OSX_ARCHITECTURES OSMIUM_ARCH_COUNT)
if(OSMIUM_ARCH_COUNT GREATER 1)
    set(OPUS_DISABLE_INTRINSICS ON)
endif()
add_subdirectory("${REPO}/mobile/third_party/mbedtls" mbedtls EXCLUDE_FROM_ALL)
add_subdirectory("${REPO}/native/deps/opus" opus EXCLUDE_FROM_ALL)

add_library(osmium_ios_engine STATIC
    "${APPLE}/AppleVideoDecoder.mm"
    "${MOBILE}/MobileCrypto.cpp"
    "${MOBILE}/MobileLan.cpp"
    "${MOBILE}/MobileLanRoute.cpp"
    "${MOBILE}/MobileTransport.cpp"
    "${MOBILE}/VideoReassembler.cpp"
    "${MOBILE}/AndroidAudioEngine.cpp"
    "${MOBILE}/OsmiumMobileApi.cpp"
)
set_source_files_properties("${APPLE}/AppleVideoDecoder.mm" PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
target_compile_definitions(osmium_ios_engine PRIVATE
    OSMIUM_IOS_CLIENT=1
    "OSMIUM_GIT_COMMIT_HASH=\"${OSMIUM_GIT_COMMIT_HASH}\"")
set_target_properties(osmium_ios_engine PROPERTIES CXX_VISIBILITY_PRESET hidden OBJCXX_VISIBILITY_PRESET hidden)
target_include_directories(osmium_ios_engine PRIVATE "${APPLE}" "${APPLE}/compat" "${MOBILE}"
    "${REPO}/native/osmium-engine/include")
target_link_libraries(osmium_ios_engine PRIVATE opus mbedx509 mbedcrypto)
