#include "audio_gateway.h"

#include <algorithm>
#include <arpa/inet.h>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <exception>
#include <fcntl.h>
#include <limits>
#include <netdb.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>
#include <utility>
#include <vector>

#include <ohaudio/native_audiostreambuilder.h>

namespace sonicmux {
namespace {

constexpr uint8_t REGISTRATION_STREAM_ID = 0;
constexpr uint8_t CAPTURE_STREAM_ID = 1;
constexpr uint8_t RETURN_STREAM_ID = 2;
constexpr std::array<uint8_t, 9> RETURN_REGISTRATION_PAYLOAD = {
    'r', 'e', 't', 'u', 'r', 'n', '.', 'v', '1'
};
constexpr uint32_t JITTER_DEFAULT_MS = 30;
constexpr uint32_t JITTER_MAX_MS = 60;
constexpr uint64_t REGISTRATION_INTERVAL_MS = 1000;
constexpr uint32_t REORDER_WINDOW_PACKETS = 6;
constexpr uint32_t MAX_FORWARD_SEQUENCE_PACKETS = 4096;
constexpr uint64_t SEQUENCE_RESYNC_AFTER_MS = 500;
constexpr size_t MAX_RING_BYTES =
    static_cast<size_t>(SAMPLE_RATE) * CHANNEL_COUNT * BYTES_PER_SAMPLE * 2;

uint64_t MonotonicMilliseconds()
{
    return static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
}

} // namespace

AudioGateway &AudioGateway::Instance()
{
    static AudioGateway gateway;
    return gateway;
}

AudioGateway::~AudioGateway()
{
    StopPlaybackCapture();
    StopReturnPlayer();
}

int32_t AudioGateway::StartPlaybackCapture(const std::string &host, uint16_t port, const std::string &token)
{
    std::lock_guard<std::mutex> guard(lifecycleMutex_);
    StopPlaybackCaptureLocked();
    if (host.empty() || port == 0 || token.empty()) {
        SetCaptureError("Capture destination or session token is invalid");
        return -1;
    }
    if (!ResolveIpv4(host, port, captureDestination_)) {
        SetCaptureError("Unable to resolve Hub IPv4 address");
        return -2;
    }

    int socketFd = socket(AF_INET, SOCK_DGRAM, 0);
    if (socketFd < 0) {
        SetCaptureError("Unable to create capture UDP socket");
        return -3;
    }
    int socketFlags = fcntl(socketFd, F_GETFL, 0);
    if (socketFlags < 0 || fcntl(socketFd, F_SETFL, socketFlags | O_NONBLOCK) != 0) {
        close(socketFd);
        SetCaptureError("Unable to configure non-blocking capture UDP");
        return -3;
    }
    captureSocket_.store(socketFd);
    captureToken_ = smx1::TokenDigest(token);
    captureSequence_.store(0);
    {
        std::lock_guard<std::mutex> captureGuard(captureMutex_);
        captureRing_.clear();
        captureRingTimestamp_ = 0;
    }

    capture_ = OH_AVScreenCapture_Create();
    if (capture_ == nullptr) {
        StopPlaybackCaptureLocked();
        SetCaptureError("AVScreenCapture is unavailable on this device");
        return -4;
    }

    OH_AVScreenCaptureCallback callbacks{};
    callbacks.onError = OnCaptureError;
    callbacks.onAudioBufferAvailable = OnAudioAvailable;
    callbacks.onVideoBufferAvailable = OnVideoAvailable;
    if (OH_AVScreenCapture_SetCallback(capture_, callbacks) != AV_SCREEN_CAPTURE_ERR_OK) {
        StopPlaybackCaptureLocked();
        SetCaptureError("Unable to register playback-capture callbacks");
        return -5;
    }
    if (OH_AVScreenCapture_SetStateCallback(capture_, OnCaptureState, this) != AV_SCREEN_CAPTURE_ERR_OK) {
        StopPlaybackCaptureLocked();
        SetCaptureError("Unable to register playback-capture state callback");
        return -6;
    }

    OH_AVScreenCaptureConfig config{};
    config.captureMode = OH_CAPTURE_HOME_SCREEN;
    config.dataType = OH_ORIGINAL_STREAM;
    config.audioInfo.micCapInfo.audioSampleRate = SAMPLE_RATE;
    config.audioInfo.micCapInfo.audioChannels = CHANNEL_COUNT;
    config.audioInfo.micCapInfo.audioSource = OH_SOURCE_INVALID;
    config.audioInfo.innerCapInfo.audioSampleRate = SAMPLE_RATE;
    config.audioInfo.innerCapInfo.audioChannels = CHANNEL_COUNT;
    config.audioInfo.innerCapInfo.audioSource = OH_ALL_PLAYBACK;
    config.videoInfo.videoCapInfo.videoSource = OH_VIDEO_SOURCE_BUTT;

    auto initResult = OH_AVScreenCapture_Init(capture_, config);
    if (initResult != AV_SCREEN_CAPTURE_ERR_OK) {
        StopPlaybackCaptureLocked();
        SetCaptureError("Playback capture init failed: " + std::to_string(initResult));
        return static_cast<int32_t>(initResult);
    }
    if (OH_AVScreenCapture_SetMicrophoneEnabled(capture_, false) != AV_SCREEN_CAPTURE_ERR_OK) {
        StopPlaybackCaptureLocked();
        SetCaptureError("Unable to guarantee microphone exclusion");
        return -7;
    }
    captureRunning_.store(true);
    auto startResult = OH_AVScreenCapture_StartScreenCapture(capture_);
    if (startResult != AV_SCREEN_CAPTURE_ERR_OK) {
        captureRunning_.store(false);
        StopPlaybackCaptureLocked();
        SetCaptureError("Playback capture was denied or unsupported: " + std::to_string(startResult));
        return static_cast<int32_t>(startResult);
    }
    SetCaptureError("");
    return 0;
}

void AudioGateway::StopPlaybackCapture()
{
    std::lock_guard<std::mutex> guard(lifecycleMutex_);
    StopPlaybackCaptureLocked();
}

void AudioGateway::StopPlaybackCaptureLocked()
{
    captureRunning_.store(false);
    if (capture_ != nullptr) {
        OH_AVScreenCapture_StopScreenCapture(capture_);
    }
    std::lock_guard<std::mutex> captureGuard(captureMutex_);
    if (capture_ != nullptr) {
        OH_AVScreenCapture_Release(capture_);
        capture_ = nullptr;
    }
    int socketFd = captureSocket_.exchange(-1);
    if (socketFd >= 0) {
        close(socketFd);
    }
    captureRing_.clear();
    captureRingTimestamp_ = 0;
}

int32_t AudioGateway::StartReturnPlayer(const std::string &host, uint16_t hubPort,
    uint16_t bindPort, const std::string &token)
{
    std::lock_guard<std::mutex> guard(lifecycleMutex_);
    StopReturnPlayerLocked();
    if (host.empty() || hubPort == 0 || bindPort == 0 || token.empty()) {
        SetReturnError("Return destination, ports, or session token is invalid");
        return -10;
    }
    if (!ResolveIpv4(host, hubPort, returnRegistrationDestination_)) {
        SetReturnError("Unable to resolve Hub return-registration address");
        return -11;
    }

    int socketFd = socket(AF_INET, SOCK_DGRAM, 0);
    if (socketFd < 0) {
        SetReturnError("Unable to create return UDP socket");
        return -12;
    }
    int reuse = 1;
    setsockopt(socketFd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    timeval timeout{0, 200000};
    setsockopt(socketFd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    sockaddr_in local{};
    local.sin_family = AF_INET;
    local.sin_addr.s_addr = htonl(INADDR_ANY);
    local.sin_port = htons(bindPort);
    if (bind(socketFd, reinterpret_cast<sockaddr *>(&local), sizeof(local)) != 0) {
        close(socketFd);
        SetReturnError("Unable to bind return UDP port " + std::to_string(bindPort));
        return -13;
    }
    returnSocket_.store(socketFd);
    returnToken_ = smx1::TokenDigest(token);
    registrationSequence_.store(0);
    expectedReturnSequence_.store(0);
    jitterTargetMs_.store(JITTER_DEFAULT_MS);
    stableReturnPackets_.store(0);
    lastReturnPacketMs_.store(0);
    {
        std::lock_guard<std::mutex> ringGuard(ringMutex_);
        returnRing_.clear();
        returnPackets_.clear();
        returnSequenceInitialized_ = false;
    }

    OH_AudioStreamBuilder *builder = nullptr;
    if (OH_AudioStreamBuilder_Create(&builder, AUDIOSTREAM_TYPE_RENDERER) != AUDIOSTREAM_SUCCESS) {
        StopReturnPlayerLocked();
        SetReturnError("Unable to create AudioRenderer builder");
        return -14;
    }
    bool configured =
        OH_AudioStreamBuilder_SetSamplingRate(builder, SAMPLE_RATE) == AUDIOSTREAM_SUCCESS &&
        OH_AudioStreamBuilder_SetChannelCount(builder, CHANNEL_COUNT) == AUDIOSTREAM_SUCCESS &&
        OH_AudioStreamBuilder_SetSampleFormat(builder, AUDIOSTREAM_SAMPLE_S16LE) == AUDIOSTREAM_SUCCESS &&
        OH_AudioStreamBuilder_SetEncodingType(builder, AUDIOSTREAM_ENCODING_TYPE_RAW) == AUDIOSTREAM_SUCCESS &&
        OH_AudioStreamBuilder_SetLatencyMode(builder, AUDIOSTREAM_LATENCY_MODE_NORMAL) == AUDIOSTREAM_SUCCESS &&
        OH_AudioStreamBuilder_SetRendererInfo(builder, AUDIOSTREAM_USAGE_MUSIC) == AUDIOSTREAM_SUCCESS &&
        OH_AudioStreamBuilder_SetRendererPrivacy(builder, AUDIO_STREAM_PRIVACY_TYPE_PRIVATE) == AUDIOSTREAM_SUCCESS &&
        OH_AudioStreamBuilder_SetRendererWriteDataCallback(builder, OnRendererWrite, this) == AUDIOSTREAM_SUCCESS;
    if (!configured) {
        OH_AudioStreamBuilder_Destroy(builder);
        StopReturnPlayerLocked();
        SetReturnError("Unable to configure a private 48 kHz AudioRenderer");
        return -15;
    }
    auto generateResult = OH_AudioStreamBuilder_GenerateRenderer(builder, &renderer_);
    OH_AudioStreamBuilder_Destroy(builder);
    if (generateResult != AUDIOSTREAM_SUCCESS || renderer_ == nullptr) {
        StopReturnPlayerLocked();
        SetReturnError("Unable to generate private AudioRenderer");
        return -16;
    }

    returnRunning_.store(true);
    returnPlaying_.store(false);
    try {
        returnThread_ = std::thread(&AudioGateway::ReturnReceiveLoop, this);
    } catch (const std::exception &error) {
        StopReturnPlayerLocked();
        SetReturnError("Unable to start return receiver: " + std::string(error.what()));
        return -17;
    } catch (...) {
        StopReturnPlayerLocked();
        SetReturnError("Unable to start return receiver");
        return -17;
    }
    auto startResult = OH_AudioRenderer_Start(renderer_);
    if (startResult != AUDIOSTREAM_SUCCESS) {
        StopReturnPlayerLocked();
        SetReturnError("AudioRenderer start failed: " + std::to_string(startResult));
        return static_cast<int32_t>(startResult);
    }
    SetReturnError("");
    return 0;
}

void AudioGateway::StopReturnPlayer()
{
    std::lock_guard<std::mutex> guard(lifecycleMutex_);
    StopReturnPlayerLocked();
}

void AudioGateway::StopReturnPlayerLocked()
{
    returnRunning_.store(false);
    returnPlaying_.store(false);
    int socketFd = returnSocket_.load();
    if (socketFd >= 0) {
        shutdown(socketFd, SHUT_RDWR);
    }
    if (returnThread_.joinable()) {
        returnThread_.join();
    }
    socketFd = returnSocket_.exchange(-1);
    if (socketFd >= 0) {
        close(socketFd);
    }
    if (renderer_ != nullptr) {
        OH_AudioRenderer_Stop(renderer_);
        OH_AudioRenderer_Release(renderer_);
        renderer_ = nullptr;
    }
    std::lock_guard<std::mutex> ringGuard(ringMutex_);
    returnRing_.clear();
    returnPackets_.clear();
    returnSequenceInitialized_ = false;
    lastReturnPacketMs_.store(0);
}

void AudioGateway::OnCaptureError(OH_AVScreenCapture *, int32_t errorCode)
{
    auto &gateway = Instance();
    gateway.captureRunning_.store(false);
    gateway.SetCaptureError("Playback capture runtime error: " + std::to_string(errorCode));
}

void AudioGateway::OnAudioAvailable(OH_AVScreenCapture *capture, bool isReady, OH_AudioCaptureSourceType type)
{
    if (isReady && type == OH_ALL_PLAYBACK) {
        auto &gateway = Instance();
        try {
            gateway.HandleAudioAvailable(capture);
        } catch (const std::exception &error) {
            gateway.captureRunning_.store(false);
            gateway.SetCaptureError("Playback capture processing failed: " + std::string(error.what()));
        } catch (...) {
            gateway.captureRunning_.store(false);
            gateway.SetCaptureError("Playback capture processing failed");
        }
    }
}

void AudioGateway::OnVideoAvailable(OH_AVScreenCapture *, bool)
{
}

void AudioGateway::OnCaptureState(OH_AVScreenCapture *, OH_AVScreenCaptureStateCode state, void *userData)
{
    auto *gateway = static_cast<AudioGateway *>(userData);
    if (gateway == nullptr) {
        return;
    }
    if (state == OH_SCREEN_CAPTURE_STATE_CANCELED || state == OH_SCREEN_CAPTURE_STATE_STOPPED_BY_USER ||
        state == OH_SCREEN_CAPTURE_STATE_INTERRUPTED_BY_OTHER || state == OH_SCREEN_CAPTURE_STATE_STOPPED_BY_CALL) {
        gateway->captureRunning_.store(false);
        gateway->SetCaptureError("Playback capture stopped by HarmonyOS: " + std::to_string(state));
    }
}

void AudioGateway::HandleAudioAvailable(OH_AVScreenCapture *capture)
{
    std::lock_guard<std::mutex> guard(captureMutex_);
    if (!captureRunning_.load() || capture != capture_) {
        return;
    }
    OH_AudioBuffer *audioBuffer = nullptr;
    auto acquireResult = OH_AVScreenCapture_AcquireAudioBuffer(capture, &audioBuffer, OH_ALL_PLAYBACK);
    if (acquireResult != AV_SCREEN_CAPTURE_ERR_OK || audioBuffer == nullptr) {
        return;
    }
    if (audioBuffer->buf == nullptr || audioBuffer->size <= 0) {
        OH_AVScreenCapture_ReleaseAudioBuffer(capture, OH_ALL_PLAYBACK);
        return;
    }

    if (captureRing_.empty()) {
        captureRingTimestamp_ = static_cast<uint64_t>(audioBuffer->timestamp);
    }
    captureRing_.insert(captureRing_.end(), audioBuffer->buf,
        audioBuffer->buf + static_cast<size_t>(audioBuffer->size));

    while (captureRing_.size() >= PCM_BYTES_PER_5_MS && captureRunning_.load()) {
        std::array<uint8_t, PCM_BYTES_PER_5_MS> chunk{};
        for (size_t index = 0; index < chunk.size(); ++index) {
            chunk[index] = captureRing_.front();
            captureRing_.pop_front();
        }
        uint32_t sequence = captureSequence_.fetch_add(1);
        auto packet = smx1::BuildPacket(
            smx1::PacketMetadata{CAPTURE_STREAM_ID, 0, sequence, captureRingTimestamp_}, captureToken_,
            chunk.data(), chunk.size());
        captureRingTimestamp_ += 5000000ULL;
        int socketFd = captureSocket_.load();
        if (socketFd >= 0) {
            auto sent = sendto(socketFd, packet.data(), packet.size(), 0,
                reinterpret_cast<sockaddr *>(&captureDestination_), sizeof(captureDestination_));
            if (sent == static_cast<ssize_t>(packet.size())) {
                packetsSent_.fetch_add(1);
            } else {
                packetsDropped_.fetch_add(1);
            }
        }
    }
    OH_AVScreenCapture_ReleaseAudioBuffer(capture, OH_ALL_PLAYBACK);
}

// NOLINTNEXTLINE(bugprone-easily-swappable-parameters)
OH_AudioData_Callback_Result AudioGateway::OnRendererWrite(OH_AudioRenderer *, void *userData,
    void *audioData, int32_t audioDataSize)
{
    auto *gateway = static_cast<AudioGateway *>(userData);
    if (gateway == nullptr || audioData == nullptr || audioDataSize <= 0) {
        return AUDIO_DATA_CALLBACK_RESULT_INVALID;
    }
    gateway->FillRendererBuffer(audioData, audioDataSize);
    return AUDIO_DATA_CALLBACK_RESULT_VALID;
}

void AudioGateway::FillRendererBuffer(void *audioData, int32_t audioDataSize)
{
    auto *target = static_cast<uint8_t *>(audioData);
    std::memset(target, 0, static_cast<size_t>(audioDataSize));
    std::lock_guard<std::mutex> guard(ringMutex_);
    size_t targetBytes = static_cast<size_t>(jitterTargetMs_.load()) * SAMPLE_RATE *
        CHANNEL_COUNT * BYTES_PER_SAMPLE / 1000;
    if (!returnPlaying_.load() && returnRing_.size() >= targetBytes) {
        returnPlaying_.store(true);
    }
    if (!returnPlaying_.load()) {
        return;
    }
    size_t available = std::min(static_cast<size_t>(audioDataSize), returnRing_.size());
    for (size_t index = 0; index < available; ++index) {
        target[index] = returnRing_.front();
        returnRing_.pop_front();
    }
    if (available < static_cast<size_t>(audioDataSize)) {
        underruns_.fetch_add(1);
        returnPlaying_.store(false);
        jitterTargetMs_.store(std::min(JITTER_MAX_MS, jitterTargetMs_.load() + 5));
        stableReturnPackets_.store(0);
    }
}

void AudioGateway::ReturnReceiveLoop()
{
    std::array<uint8_t, 2048> packet{};
    uint64_t lastRegistrationMs = 0;
    while (returnRunning_.load()) {
        int socketFd = returnSocket_.load();
        if (socketFd < 0) {
            break;
        }
        uint64_t nowMs = MonotonicMilliseconds();
        if (lastRegistrationMs == 0 || nowMs - lastRegistrationMs >= REGISTRATION_INTERVAL_MS) {
            if (SendReturnRegistration()) {
                lastRegistrationMs = nowMs;
            } else {
                packetsDropped_.fetch_add(1);
            }
        }
        auto received = recvfrom(socketFd, packet.data(), packet.size(), 0, nullptr, nullptr);
        if (received < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
                continue;
            }
            if (returnRunning_.load()) {
                SetReturnError("Return UDP receive failed: " + std::to_string(errno));
                returnRunning_.store(false);
            }
            break;
        }
        size_t packetSize = static_cast<size_t>(received);
        smx1::PacketView parsed{};
        if (!smx1::ParsePacket(packet.data(), packetSize, returnToken_, parsed) ||
            parsed.metadata.streamId != RETURN_STREAM_ID ||
            parsed.payloadSize != PCM_BYTES_PER_5_MS) {
            packetsDropped_.fetch_add(1);
            continue;
        }
        uint32_t sequence = parsed.metadata.sequence;
        uint64_t arrivalMs = MonotonicMilliseconds();
        bool accepted = false;
        uint32_t flushedPackets = 0;
        {
            std::lock_guard<std::mutex> guard(ringMutex_);
            if (!returnSequenceInitialized_) {
                expectedReturnSequence_.store(sequence);
                returnSequenceInitialized_ = true;
            }
            uint32_t expected = expectedReturnSequence_.load();
            uint32_t forwardDistance = sequence - expected;
            if (forwardDistance <= MAX_FORWARD_SEQUENCE_PACKETS) {
                std::vector<uint8_t> payload(parsed.payload, parsed.payload + parsed.payloadSize);
                accepted = returnPackets_.emplace(sequence, std::move(payload)).second;
            } else {
                uint64_t lastPacketMs = lastReturnPacketMs_.load();
                if (lastPacketMs == 0 || arrivalMs - lastPacketMs >= SEQUENCE_RESYNC_AFTER_MS) {
                    returnPackets_.clear();
                    returnRing_.clear();
                    returnPlaying_.store(false);
                    expectedReturnSequence_.store(sequence);
                    jitterTargetMs_.store(std::min(JITTER_MAX_MS, jitterTargetMs_.load() + 5));
                    stableReturnPackets_.store(0);
                    packetsDropped_.fetch_add(1);
                    std::vector<uint8_t> payload(parsed.payload, parsed.payload + parsed.payloadSize);
                    accepted = returnPackets_.emplace(sequence, std::move(payload)).second;
                }
            }
            if (accepted) {
                lastReturnPacketMs_.store(arrivalMs);
            }

            auto flushReady = [&]() {
                auto ready = returnPackets_.find(expectedReturnSequence_.load());
                while (ready != returnPackets_.end()) {
                    while (returnRing_.size() + ready->second.size() > MAX_RING_BYTES && !returnRing_.empty()) {
                        returnRing_.pop_front();
                    }
                    returnRing_.insert(returnRing_.end(), ready->second.begin(), ready->second.end());
                    returnPackets_.erase(ready);
                    expectedReturnSequence_.store(expectedReturnSequence_.load() + 1);
                    flushedPackets += 1;
                    ready = returnPackets_.find(expectedReturnSequence_.load());
                }
            };

            flushReady();
            if (returnPackets_.size() >= REORDER_WINDOW_PACKETS) {
                uint32_t currentExpected = expectedReturnSequence_.load();
                uint32_t nearestDistance = std::numeric_limits<uint32_t>::max();
                uint32_t firstAvailable = currentExpected;
                for (const auto &candidate : returnPackets_) {
                    uint32_t distance = candidate.first - currentExpected;
                    if (distance < nearestDistance) {
                        nearestDistance = distance;
                        firstAvailable = candidate.first;
                    }
                }
                if (nearestDistance > 0 && nearestDistance <= MAX_FORWARD_SEQUENCE_PACKETS) {
                    packetsDropped_.fetch_add(nearestDistance);
                    expectedReturnSequence_.store(firstAvailable);
                    jitterTargetMs_.store(std::min(JITTER_MAX_MS, jitterTargetMs_.load() + 5));
                    stableReturnPackets_.store(0);
                    flushReady();
                }
            }
        }
        if (!accepted) {
            packetsDropped_.fetch_add(1);
            continue;
        }
        packetsReceived_.fetch_add(1);
        if (flushedPackets > 0) {
            uint32_t stable = stableReturnPackets_.fetch_add(flushedPackets) + flushedPackets;
            if (stable >= 400 && jitterTargetMs_.load() > JITTER_DEFAULT_MS) {
                jitterTargetMs_.store(std::max(JITTER_DEFAULT_MS, jitterTargetMs_.load() - 5));
                stableReturnPackets_.store(0);
            }
        }
    }
}

bool AudioGateway::SendReturnRegistration()
{
    int socketFd = returnSocket_.load();
    if (socketFd < 0) {
        return false;
    }
    uint32_t sequence = registrationSequence_.fetch_add(1);
    uint64_t timestamp = static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
    auto packet = smx1::BuildPacket(
        smx1::PacketMetadata{REGISTRATION_STREAM_ID, 0, sequence, timestamp}, returnToken_,
        RETURN_REGISTRATION_PAYLOAD.data(), RETURN_REGISTRATION_PAYLOAD.size());
    auto sent = sendto(socketFd, packet.data(), packet.size(), 0,
        reinterpret_cast<sockaddr *>(&returnRegistrationDestination_),
        sizeof(returnRegistrationDestination_));
    return sent == static_cast<ssize_t>(packet.size());
}

GatewayStatus AudioGateway::GetStatus() const
{
    size_t bufferedBytes = 0;
    {
        std::lock_guard<std::mutex> guard(ringMutex_);
        bufferedBytes = returnRing_.size();
    }
    std::string captureError;
    std::string returnError;
    {
        std::lock_guard<std::mutex> guard(statusMutex_);
        captureError = captureError_;
        returnError = returnError_;
    }
    uint32_t bufferedMs = static_cast<uint32_t>((bufferedBytes * 1000) /
        (static_cast<size_t>(SAMPLE_RATE) * CHANNEL_COUNT * BYTES_PER_SAMPLE));
    return GatewayStatus{
        captureRunning_.load(), returnRunning_.load(), returnPlaying_.load(), packetsSent_.load(),
        packetsReceived_.load(), packetsDropped_.load(), underruns_.load(), bufferedMs,
        jitterTargetMs_.load(), captureError, returnError
    };
}

void AudioGateway::SetCaptureError(const std::string &message)
{
    std::lock_guard<std::mutex> guard(statusMutex_);
    captureError_ = message;
}

void AudioGateway::SetReturnError(const std::string &message)
{
    std::lock_guard<std::mutex> guard(statusMutex_);
    returnError_ = message;
}

bool AudioGateway::ResolveIpv4(const std::string &host, uint16_t port, sockaddr_in &address)
{
    address = {};
    address.sin_family = AF_INET;
    address.sin_port = htons(port);
    if (inet_pton(AF_INET, host.c_str(), &address.sin_addr) == 1) {
        return true;
    }
    addrinfo hints{};
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_DGRAM;
    addrinfo *result = nullptr;
    if (getaddrinfo(host.c_str(), nullptr, &hints, &result) != 0 || result == nullptr) {
        return false;
    }
    address.sin_addr = reinterpret_cast<sockaddr_in *>(result->ai_addr)->sin_addr;
    freeaddrinfo(result);
    return true;
}

} // namespace sonicmux
