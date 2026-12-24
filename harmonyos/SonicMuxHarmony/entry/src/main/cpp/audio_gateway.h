#ifndef SONICMUX_AUDIO_GATEWAY_H
#define SONICMUX_AUDIO_GATEWAY_H

#include <array>
#include <atomic>
#include <cstdint>
#include <deque>
#include <map>
#include <mutex>
#include <netinet/in.h>
#include <string>
#include <thread>
#include <vector>

#include <multimedia/player_framework/native_avscreen_capture.h>
#include <ohaudio/native_audiorenderer.h>

#include "smx1_protocol.h"

namespace sonicmux {

constexpr int32_t SAMPLE_RATE = 48000;
constexpr int32_t CHANNEL_COUNT = 2;
constexpr int32_t BYTES_PER_SAMPLE = 2;
constexpr size_t PCM_BYTES_PER_5_MS = 960;
constexpr size_t SMX1_HEADER_BYTES = smx1::HEADER_BYTES;

struct GatewayStatus {
    bool captureRunning;
    bool returnRunning;
    bool returnPlaying;
    uint64_t packetsSent;
    uint64_t packetsReceived;
    uint64_t packetsDropped;
    uint64_t underruns;
    uint32_t bufferedMs;
    uint32_t jitterTargetMs;
    std::string captureError;
    std::string returnError;
};

class AudioGateway final {
public:
    static AudioGateway &Instance();

    int32_t StartPlaybackCapture(const std::string &host, uint16_t port, const std::string &token);
    void StopPlaybackCapture();
    int32_t StartReturnPlayer(const std::string &host, uint16_t hubPort,
        uint16_t bindPort, const std::string &token);
    void StopReturnPlayer();
    GatewayStatus GetStatus() const;

private:
    // STL container construction may report allocation failure during singleton startup.
    AudioGateway() = default; // NOLINT(bugprone-exception-escape)
    ~AudioGateway();
    AudioGateway(const AudioGateway &) = delete;
    AudioGateway &operator=(const AudioGateway &) = delete;

    static void OnCaptureError(OH_AVScreenCapture *capture, int32_t errorCode);
    static void OnAudioAvailable(OH_AVScreenCapture *capture, bool isReady, OH_AudioCaptureSourceType type);
    static void OnVideoAvailable(OH_AVScreenCapture *capture, bool isReady);
    static void OnCaptureState(OH_AVScreenCapture *capture, OH_AVScreenCaptureStateCode state, void *userData);
    // Parameter order is fixed by the HarmonyOS audio callback ABI.
    static OH_AudioData_Callback_Result OnRendererWrite(OH_AudioRenderer *renderer, void *userData,
        void *audioData, int32_t audioDataSize);

    void HandleAudioAvailable(OH_AVScreenCapture *capture);
    void ReturnReceiveLoop();
    void FillRendererBuffer(void *audioData, int32_t audioDataSize);
    bool SendReturnRegistration();
    void StopPlaybackCaptureLocked();
    void StopReturnPlayerLocked();
    void SetCaptureError(const std::string &message);
    void SetReturnError(const std::string &message);

    static bool ResolveIpv4(const std::string &host, uint16_t port, sockaddr_in &address);

    mutable std::mutex lifecycleMutex_;
    mutable std::mutex statusMutex_;
    mutable std::mutex ringMutex_;
    mutable std::mutex captureMutex_;

    OH_AVScreenCapture *capture_ = nullptr;
    OH_AudioRenderer *renderer_ = nullptr;
    std::atomic<int> captureSocket_{-1};
    std::atomic<int> returnSocket_{-1};
    sockaddr_in captureDestination_{};
    sockaddr_in returnRegistrationDestination_{};
    std::array<uint8_t, 16> captureToken_{};
    std::array<uint8_t, 16> returnToken_{};
    std::deque<uint8_t> captureRing_;
    uint64_t captureRingTimestamp_ = 0;
    std::deque<uint8_t> returnRing_;
    std::map<uint32_t, std::vector<uint8_t>> returnPackets_;
    bool returnSequenceInitialized_ = false;
    std::thread returnThread_;

    std::atomic<bool> captureRunning_{false};
    std::atomic<bool> returnRunning_{false};
    std::atomic<bool> returnPlaying_{false};
    std::atomic<uint32_t> captureSequence_{0};
    std::atomic<uint32_t> registrationSequence_{0};
    std::atomic<uint32_t> expectedReturnSequence_{0};
    std::atomic<uint32_t> jitterTargetMs_{30};
    std::atomic<uint32_t> stableReturnPackets_{0};
    std::atomic<uint64_t> lastReturnPacketMs_{0};
    std::atomic<uint64_t> packetsSent_{0};
    std::atomic<uint64_t> packetsReceived_{0};
    std::atomic<uint64_t> packetsDropped_{0};
    std::atomic<uint64_t> underruns_{0};
    std::string captureError_;
    std::string returnError_;
};

} // namespace sonicmux

#endif
