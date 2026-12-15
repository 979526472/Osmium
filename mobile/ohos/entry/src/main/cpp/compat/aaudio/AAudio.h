#pragma once

#include <ohaudio/native_audiostreambuilder.h>
#include <ohaudio/native_audiorenderer.h>
#include <ohaudio/native_audiocapturer.h>

#include <ctime>
#include <memory>
#include <new>

using aaudio_result_t = int32_t;
using aaudio_format_t = int32_t;
using aaudio_data_callback_result_t = int32_t;
constexpr int AAUDIO_OK = 0, AAUDIO_CALLBACK_RESULT_CONTINUE = 0;
constexpr int AAUDIO_DIRECTION_INPUT = 1, AAUDIO_DIRECTION_OUTPUT = 0;
constexpr int AAUDIO_FORMAT_PCM_FLOAT = 1, AAUDIO_FORMAT_PCM_I16 = 2;
constexpr int AAUDIO_PERFORMANCE_MODE_NONE = 0, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY = 1;
constexpr int AAUDIO_SHARING_MODE_SHARED = 0, AAUDIO_CONTENT_TYPE_MUSIC = 0;
constexpr int AAUDIO_USAGE_MEDIA = 0, AAUDIO_INPUT_PRESET_VOICE_COMMUNICATION = 0;

struct AAudioStream;
using DataCallback = aaudio_data_callback_result_t (*)(AAudioStream*, void*, void*, int32_t);
using ErrorCallback = void (*)(AAudioStream*, void*, aaudio_result_t);

struct AAudioStreamBuilder {
    int32_t direction = AAUDIO_DIRECTION_OUTPUT;
    int32_t rate = 48000;
    int32_t channels = 2;
    aaudio_format_t format = AAUDIO_FORMAT_PCM_FLOAT;
    int32_t mode = AAUDIO_PERFORMANCE_MODE_NONE;
    ErrorCallback error = nullptr;
    void* errorContext = nullptr;
    DataCallback data = nullptr;
    void* context = nullptr;
};

struct AAudioStream {
    OH_AudioRenderer* output = nullptr;
    OH_AudioCapturer* input = nullptr;
    AAudioStreamBuilder config{};
    int32_t stride = 0;
    ~AAudioStream();
    int32_t burst = 0;
};

inline aaudio_result_t AAudio_createStreamBuilder(AAudioStreamBuilder** builder) {
    *builder = new (std::nothrow) AAudioStreamBuilder;
    return *builder ? AAUDIO_OK : -1;
}
inline void AAudioStreamBuilder_delete(AAudioStreamBuilder* builder) { delete builder; }
inline void AAudioStreamBuilder_setDirection(AAudioStreamBuilder* b, int32_t v) { b->direction = v; }
inline void AAudioStreamBuilder_setSampleRate(AAudioStreamBuilder* b, int32_t v) { b->rate = v; }
inline void AAudioStreamBuilder_setChannelCount(AAudioStreamBuilder* b, int32_t v) { b->channels = v; }
inline void AAudioStreamBuilder_setFormat(AAudioStreamBuilder* b, aaudio_format_t v) { b->format = v; }
inline void AAudioStreamBuilder_setSharingMode(AAudioStreamBuilder*, int32_t) {}
inline void AAudioStreamBuilder_setPerformanceMode(AAudioStreamBuilder* b, int32_t mode) { b->mode = mode; }
inline void AAudioStreamBuilder_setErrorCallback(AAudioStreamBuilder* b, ErrorCallback fn, void* ctx) {
    b->error = fn;
    b->errorContext = ctx;
}
inline void AAudioStreamBuilder_setDataCallback(AAudioStreamBuilder* b, DataCallback fn, void* ctx) {
    b->data = fn;
    b->context = ctx;
}

aaudio_result_t AAudioStreamBuilder_openStream(const AAudioStreamBuilder* builder, AAudioStream** out);
aaudio_result_t AAudioStream_requestStart(AAudioStream* stream);
void AAudioStream_requestStop(AAudioStream* stream);
inline void AAudioStream_close(AAudioStream* stream) { delete stream; }
inline int32_t AAudioStream_getFramesPerBurst(AAudioStream* stream) { return stream->burst; }
inline int32_t AAudioStream_getBufferCapacityInFrames(AAudioStream* stream) { return stream->burst * 3; }
inline int32_t AAudioStream_getBufferSizeInFrames(AAudioStream* stream) { return stream->burst; }
inline int32_t AAudioStream_setBufferSizeInFrames(AAudioStream* stream, int32_t) { return stream->burst; }
inline int64_t AAudioStream_getFramesWritten(AAudioStream* stream) {
    int64_t written = 0;
    OH_AudioRenderer_GetFramesWritten(stream->output, &written);
    return written;
}
inline aaudio_result_t AAudioStream_getTimestamp(AAudioStream* stream, clockid_t clock,
                                                 int64_t* frames, int64_t* nanos) {
    return OH_AudioRenderer_GetTimestamp(stream->output, clock, frames, nanos);
}
