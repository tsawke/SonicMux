#include <napi/native_api.h>

#include <cmath>
#include <cstdint>
#include <string>
#include <vector>

#include "audio_gateway.h"

namespace {

bool StringArgument(napi_env env, napi_value value, const char *name, std::string &result)
{
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) {
        std::string message = std::string(name) + " must be a string";
        napi_throw_type_error(env, nullptr, message.c_str());
        return false;
    }
    std::vector<char> buffer(length + 1, '\0');
    if (napi_get_value_string_utf8(env, value, buffer.data(), buffer.size(), &length) != napi_ok) {
        std::string message = std::string("Unable to read ") + name;
        napi_throw_error(env, nullptr, message.c_str());
        return false;
    }
    result.assign(buffer.data(), length);
    if (result.empty()) {
        std::string message = std::string(name) + " must not be empty";
        napi_throw_type_error(env, nullptr, message.c_str());
        return false;
    }
    return true;
}

napi_value IntValue(napi_env env, int64_t value)
{
    napi_value result = nullptr;
    napi_create_int64(env, value, &result);
    return result;
}

napi_value BoolValue(napi_env env, bool value)
{
    napi_value result = nullptr;
    napi_get_boolean(env, value, &result);
    return result;
}

napi_value StringValue(napi_env env, const std::string &value)
{
    napi_value result = nullptr;
    napi_create_string_utf8(env, value.c_str(), value.size(), &result);
    return result;
}

void SetProperty(napi_env env, napi_value object, const char *name, napi_value value)
{
    napi_set_named_property(env, object, name, value);
}

bool PortArgument(napi_env env, napi_value value, uint16_t &port)
{
    double rawPort = 0;
    if (napi_get_value_double(env, value, &rawPort) != napi_ok || !std::isfinite(rawPort) ||
        std::floor(rawPort) != rawPort || rawPort <= 0 || rawPort > 65535) {
        napi_throw_range_error(env, nullptr, "port must be an integer between 1 and 65535");
        return false;
    }
    port = static_cast<uint16_t>(rawPort);
    return true;
}

napi_value GetCapabilities(napi_env env, napi_callback_info)
{
    napi_value result = nullptr;
    napi_create_object(env, &result);
    SetProperty(env, result, "playbackCapture", BoolValue(env, true));
    SetProperty(env, result, "returnRenderer", BoolValue(env, true));
    SetProperty(env, result, "sampleRate", IntValue(env, sonicmux::SAMPLE_RATE));
    SetProperty(env, result, "channels", IntValue(env, sonicmux::CHANNEL_COUNT));
    SetProperty(env, result, "packetMs", IntValue(env, 5));
    SetProperty(env, result, "packetHeaderBytes", IntValue(env, sonicmux::SMX1_HEADER_BYTES));
    return result;
}

napi_value StartPlaybackCapture(napi_env env, napi_callback_info info)
{
    size_t argc = 3;
    napi_value argv[3] = { nullptr, nullptr, nullptr };
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok) {
        napi_throw_error(env, nullptr, "Unable to read startPlaybackCapture arguments");
        return nullptr;
    }
    if (argc < 3) {
        napi_throw_type_error(env, nullptr, "startPlaybackCapture(host, port, token) requires 3 arguments");
        return nullptr;
    }
    uint16_t port = 0;
    if (!PortArgument(env, argv[1], port)) {
        return nullptr;
    }
    std::string host;
    std::string token;
    if (!StringArgument(env, argv[0], "host", host) ||
        !StringArgument(env, argv[2], "token", token)) {
        return nullptr;
    }
    int32_t code = sonicmux::AudioGateway::Instance().StartPlaybackCapture(host, port, token);
    return IntValue(env, code);
}

napi_value StopPlaybackCapture(napi_env env, napi_callback_info)
{
    sonicmux::AudioGateway::Instance().StopPlaybackCapture();
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

napi_value StartReturnPlayer(napi_env env, napi_callback_info info)
{
    size_t argc = 4;
    napi_value argv[4] = { nullptr, nullptr, nullptr, nullptr };
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok) {
        napi_throw_error(env, nullptr, "Unable to read startReturnPlayer arguments");
        return nullptr;
    }
    if (argc < 4) {
        napi_throw_type_error(env, nullptr,
            "startReturnPlayer(host, hubPort, bindPort, token) requires 4 arguments");
        return nullptr;
    }
    std::string host;
    if (!StringArgument(env, argv[0], "host", host)) {
        return nullptr;
    }
    uint16_t hubPort = 0;
    uint16_t bindPort = 0;
    if (!PortArgument(env, argv[1], hubPort) || !PortArgument(env, argv[2], bindPort)) {
        return nullptr;
    }
    std::string token;
    if (!StringArgument(env, argv[3], "token", token)) {
        return nullptr;
    }
    int32_t code = sonicmux::AudioGateway::Instance().StartReturnPlayer(
        host, hubPort, bindPort, token);
    return IntValue(env, code);
}

napi_value StopReturnPlayer(napi_env env, napi_callback_info)
{
    sonicmux::AudioGateway::Instance().StopReturnPlayer();
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

napi_value GetStatus(napi_env env, napi_callback_info)
{
    auto status = sonicmux::AudioGateway::Instance().GetStatus();
    napi_value result = nullptr;
    napi_create_object(env, &result);
    SetProperty(env, result, "captureRunning", BoolValue(env, status.captureRunning));
    SetProperty(env, result, "returnRunning", BoolValue(env, status.returnRunning));
    SetProperty(env, result, "returnPlaying", BoolValue(env, status.returnPlaying));
    SetProperty(env, result, "packetsSent", IntValue(env, static_cast<int64_t>(status.packetsSent)));
    SetProperty(env, result, "packetsReceived", IntValue(env, static_cast<int64_t>(status.packetsReceived)));
    SetProperty(env, result, "packetsDropped", IntValue(env, static_cast<int64_t>(status.packetsDropped)));
    SetProperty(env, result, "underruns", IntValue(env, static_cast<int64_t>(status.underruns)));
    SetProperty(env, result, "bufferedMs", IntValue(env, status.bufferedMs));
    SetProperty(env, result, "jitterTargetMs", IntValue(env, status.jitterTargetMs));
    SetProperty(env, result, "captureError", StringValue(env, status.captureError));
    SetProperty(env, result, "returnError", StringValue(env, status.returnError));
    return result;
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor descriptors[] = {
        { "getCapabilities", nullptr, GetCapabilities, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "startPlaybackCapture", nullptr, StartPlaybackCapture, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "stopPlaybackCapture", nullptr, StopPlaybackCapture, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "startReturnPlayer", nullptr, StartReturnPlayer, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "stopReturnPlayer", nullptr, StopReturnPlayer, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "getStatus", nullptr, GetStatus, nullptr, nullptr, nullptr, napi_default, nullptr }
    };
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors);
    return exports;
}

} // namespace

NAPI_MODULE(sonicmux_audio, Init)
