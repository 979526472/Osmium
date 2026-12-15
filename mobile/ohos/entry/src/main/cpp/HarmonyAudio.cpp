#include <aaudio/AAudio.h>

AAudioStream::~AAudioStream()
{
    if (output) OH_AudioRenderer_Release(output);
    if (input) OH_AudioCapturer_Release(input);
}

static bool Open(AAudioStream& stream, bool fast)
{
    const auto& config = stream.config;
    const bool capture = config.direction == AAUDIO_DIRECTION_INPUT;
    OH_AudioStreamBuilder* builder = nullptr;
    if (OH_AudioStreamBuilder_Create(&builder, capture ? AUDIOSTREAM_TYPE_CAPTURER :
        AUDIOSTREAM_TYPE_RENDERER) != AUDIOSTREAM_SUCCESS) return false;
    std::unique_ptr<OH_AudioStreamBuilder, decltype(&OH_AudioStreamBuilder_Destroy)> guard(
        builder, OH_AudioStreamBuilder_Destroy);
    const auto format = config.format == AAUDIO_FORMAT_PCM_FLOAT ? AUDIOSTREAM_SAMPLE_F32LE : AUDIOSTREAM_SAMPLE_S16LE;
    stream.stride = config.channels * (format == AUDIOSTREAM_SAMPLE_F32LE ? 4 : 2);
    if (OH_AudioStreamBuilder_SetSamplingRate(builder, config.rate) != AUDIOSTREAM_SUCCESS ||
        OH_AudioStreamBuilder_SetChannelCount(builder, config.channels) != AUDIOSTREAM_SUCCESS ||
        OH_AudioStreamBuilder_SetSampleFormat(builder, format) != AUDIOSTREAM_SUCCESS) return false;
    if (fast && OH_AudioStreamBuilder_SetLatencyMode(builder, AUDIOSTREAM_LATENCY_MODE_FAST) != AUDIOSTREAM_SUCCESS)
        return false;
    if (capture)
    {
        OH_AudioStreamBuilder_SetCapturerInfo(builder, AUDIOSTREAM_SOURCE_TYPE_MIC);
        if (OH_AudioStreamBuilder_SetCapturerReadDataCallback(builder,
            [](OH_AudioCapturer*, void* ctx, void* pcm, int32_t bytes) {
                auto* s = static_cast<AAudioStream*>(ctx);
                if (pcm && bytes > 0) s->config.data(s, s->config.context, pcm, bytes / s->stride);
            }, &stream) != AUDIOSTREAM_SUCCESS ||
            OH_AudioStreamBuilder_GenerateCapturer(builder, &stream.input) != AUDIOSTREAM_SUCCESS) return false;
        OH_AudioCapturer_GetFrameSizeInCallback(stream.input, &stream.burst);
    }
    else
    {
        OH_AudioStreamBuilder_SetRendererInfo(builder, AUDIOSTREAM_USAGE_GAME);
        OH_AudioStreamBuilder_SetRendererErrorCallback(builder,
            [](OH_AudioRenderer*, void* ctx, OH_AudioStream_Result error) {
                auto* s = static_cast<AAudioStream*>(ctx);
                if (s->config.error) s->config.error(s, s->config.errorContext, error);
            }, &stream);
        if (OH_AudioStreamBuilder_SetRendererWriteDataCallback(builder,
            [](OH_AudioRenderer*, void* ctx, void* pcm, int32_t bytes) {
                auto* s = static_cast<AAudioStream*>(ctx);
                if (!pcm || bytes <= 0 || bytes % s->stride) return AUDIO_DATA_CALLBACK_RESULT_INVALID;
                s->config.data(s, s->config.context, pcm, bytes / s->stride);
                return AUDIO_DATA_CALLBACK_RESULT_VALID;
            }, &stream) != AUDIOSTREAM_SUCCESS ||
            OH_AudioStreamBuilder_GenerateRenderer(builder, &stream.output) != AUDIOSTREAM_SUCCESS) return false;
        OH_AudioRenderer_GetFrameSizeInCallback(stream.output, &stream.burst);
    }
    if (stream.burst <= 0) stream.burst = config.rate / 100;
    return true;
}

aaudio_result_t AAudioStreamBuilder_openStream(const AAudioStreamBuilder* builder, AAudioStream** out)
{
    if (!builder || !out || !builder->data || builder->channels < 1) return -1;
    *out = nullptr;
    for (int fast = builder->mode == AAUDIO_PERFORMANCE_MODE_LOW_LATENCY; fast >= 0; --fast)
    {
        auto stream = std::make_unique<AAudioStream>();
        stream->config = *builder;
        if (!Open(*stream, fast)) continue;
        *out = stream.release();
        return AAUDIO_OK;
    }
    return -1;
}

aaudio_result_t AAudioStream_requestStart(AAudioStream* stream)
{
    return stream->input ? OH_AudioCapturer_Start(stream->input) : OH_AudioRenderer_Start(stream->output);
}

void AAudioStream_requestStop(AAudioStream* stream)
{
    if (stream->input) OH_AudioCapturer_Stop(stream->input);
    if (stream->output) OH_AudioRenderer_Stop(stream->output);
}
