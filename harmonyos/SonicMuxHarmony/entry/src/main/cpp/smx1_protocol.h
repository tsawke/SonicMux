#ifndef SONICMUX_SMX1_PROTOCOL_H
#define SONICMUX_SMX1_PROTOCOL_H

#include <array>
#include <cstddef>
#include <cstdint>
#include <string_view>
#include <vector>

namespace sonicmux::smx1 {

constexpr uint8_t PROTOCOL_VERSION = 1;
constexpr size_t TOKEN_BYTES = 16;
constexpr size_t HEADER_BYTES = 38;

struct PacketMetadata {
    uint8_t streamId = 0;
    uint16_t flags = 0;
    uint32_t sequence = 0;
    uint64_t timestamp = 0;
};

struct PacketView {
    PacketMetadata metadata{};
    const uint8_t *payload = nullptr;
    size_t payloadSize = 0;
};

std::array<uint8_t, TOKEN_BYTES> TokenDigest(std::string_view token);

std::vector<uint8_t> BuildPacket(const PacketMetadata &metadata,
    const std::array<uint8_t, TOKEN_BYTES> &token, const uint8_t *payload, size_t payloadSize);

bool ParsePacket(const uint8_t *data, size_t size,
    const std::array<uint8_t, TOKEN_BYTES> &expectedToken, PacketView &view);

} // namespace sonicmux::smx1

#endif
