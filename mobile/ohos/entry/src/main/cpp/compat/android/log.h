#pragma once

#include <hilog/log.h>
#include <cstdarg>
#include <cstdio>

constexpr auto ANDROID_LOG_DEBUG = LOG_DEBUG;
constexpr auto ANDROID_LOG_INFO = LOG_INFO;
constexpr auto ANDROID_LOG_WARN = LOG_WARN;
constexpr auto ANDROID_LOG_ERROR = LOG_ERROR;

inline int __android_log_print(LogLevel level, const char* tag, const char* format, ...)
{
    char message[768]{};
    va_list args;
    va_start(args, format);
    std::vsnprintf(message, sizeof(message), format, args);
    va_end(args);
    return OH_LOG_Print(LOG_APP, level, 0x0D01, tag, "%{private}s", message);
}
