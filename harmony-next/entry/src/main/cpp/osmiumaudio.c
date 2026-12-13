#include <napi/native_api.h>
#include <opus.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>

typedef struct {
    OpusDecoder *opus;
} Decoder;

static void finalize(napi_env env, void *data, void *hint)
{
    Decoder *decoder = data;
    if (decoder->opus) opus_decoder_destroy(decoder->opus);
    free(decoder);
}

static napi_value create(napi_env env, napi_callback_info info)
{
    napi_value result;
    napi_get_null(env, &result);
    Decoder *decoder = calloc(1, sizeof(*decoder));
    if (!decoder) return result;
    int error = OPUS_OK;
    decoder->opus = opus_decoder_create(48000, 2, &error);
    if (error != OPUS_OK || !decoder->opus ||
        napi_create_external(env, decoder, finalize, NULL, &result) != napi_ok) {
        finalize(env, decoder, NULL);
        napi_get_null(env, &result);
    }
    return result;
}

static Decoder *get_decoder(napi_env env, napi_value external)
{
    void *data = NULL;
    if (napi_get_value_external(env, external, &data) != napi_ok) return NULL;
    return data;
}

static napi_value reset(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value args[1];
    if (napi_get_cb_info(env, info, &argc, args, NULL, NULL) == napi_ok && argc == 1) {
        Decoder *decoder = get_decoder(env, args[0]);
        if (decoder && decoder->opus) opus_decoder_ctl(decoder->opus, OPUS_RESET_STATE);
    }
    return NULL;
}

static napi_value close_decoder(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value args[1];
    if (napi_get_cb_info(env, info, &argc, args, NULL, NULL) == napi_ok && argc == 1) {
        Decoder *decoder = get_decoder(env, args[0]);
        if (decoder && decoder->opus) {
            opus_decoder_destroy(decoder->opus);
            decoder->opus = NULL;
        }
    }
    return NULL;
}

static napi_value decode(napi_env env, napi_callback_info info)
{
    size_t argc = 4;
    napi_value args[4];
    napi_value result;
    napi_get_null(env, &result);
    if (napi_get_cb_info(env, info, &argc, args, NULL, NULL) != napi_ok || argc != 4) return result;

    Decoder *decoder = get_decoder(env, args[0]);
    if (!decoder || !decoder->opus) return result;
    int32_t frames = 0;
    bool fec = false;
    if (napi_get_value_int32(env, args[2], &frames) != napi_ok ||
        napi_get_value_bool(env, args[3], &fec) != napi_ok ||
        frames < 120 || frames > 5760 || frames % 120 != 0) return result;

    void *input = NULL;
    size_t length = 0;
    napi_valuetype inputType;
    if (napi_typeof(env, args[1], &inputType) != napi_ok) return result;
    if (inputType != napi_null &&
        (napi_get_arraybuffer_info(env, args[1], &input, &length) != napi_ok ||
         length == 0 || length > 4096)) return result;

    void *output = NULL;
    napi_value buffer;
    if (napi_create_arraybuffer(env, frames * 2 * sizeof(opus_int16), &output, &buffer) != napi_ok) return result;
    int decoded = opus_decode(decoder->opus, input, (opus_int32)length, output, frames, input && fec);
    if (decoded != frames) return result;
    return buffer;
}

static napi_value initialize(napi_env env, napi_value exports)
{
    const napi_property_descriptor methods[] = {
        {"create", NULL, create, NULL, NULL, NULL, napi_default, NULL},
        {"reset", NULL, reset, NULL, NULL, NULL, napi_default, NULL},
        {"close", NULL, close_decoder, NULL, NULL, NULL, napi_default, NULL},
        {"decode", NULL, decode, NULL, NULL, NULL, napi_default, NULL},
    };
    napi_define_properties(env, exports, sizeof(methods) / sizeof(methods[0]), methods);
    return exports;
}

static napi_module module = {
    .nm_version = 1,
    .nm_register_func = initialize,
    .nm_modname = "osmiumaudio",
};

__attribute__((constructor)) static void register_audio_module(void)
{
    napi_module_register(&module);
}
