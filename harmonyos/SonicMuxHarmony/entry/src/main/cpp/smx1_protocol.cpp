#include "smx1_protocol.h"

#include <algorithm>
#include <cstring>
#include <limits>

namespace sonicmux::smx1 {
namespace {

constexpr size_t MAGIC_BYTES = 4;
constexpr size_t VERSION_OFFSET = 4;
constexpr size_t STREAM_OFFSET = 5;
constexpr size_t FLAGS_OFFSET = 6;
constexpr size_t SEQUENCE_OFFSET = 8;
constexpr size_t TIMESTAMP_OFFSET = 12;
constexpr size_t PAYLOAD_LENGTH_OFFSET = 20;
constexpr size_t TOKEN_OFFSET = 22;

void WriteU16(uint8_t *target, uint16_t value)
{
    target[0] = static_cast<uint8_t>((value >> 8) & 0xff);
    target[1] = static_cast<uint8_t>(value & 0xff);
}

void WriteU32(uint8_t *target, uint32_t value)
{
    target[0] = static_cast<uint8_t>((value >> 24) & 0xff);
    target[1] = static_cast<uint8_t>((value >> 16) & 0xff);
    target[2] = static_cast<uint8_t>((value >> 8) & 0xff);
    target[3] = static_cast<uint8_t>(value & 0xff);
}

void WriteU64(uint8_t *target, uint64_t value)
{
    for (size_t index = 0; index < 8; ++index) {
        target[index] = static_cast<uint8_t>((value >> ((7 - index) * 8)) & 0xff);
    }
}

uint16_t ReadU16(const uint8_t *source)
{
    return static_cast<uint16_t>((static_cast<uint16_t>(source[0]) << 8) | source[1]);
}

uint32_t ReadU32(const uint8_t *source)
{
    return (static_cast<uint32_t>(source[0]) << 24) |
        (static_cast<uint32_t>(source[1]) << 16) |
        (static_cast<uint32_t>(source[2]) << 8) |
        static_cast<uint32_t>(source[3]);
}

uint64_t ReadU64(const uint8_t *source)
{
    uint64_t value = 0;
    for (size_t index = 0; index < 8; ++index) {
        value = (value << 8) | source[index];
    }
    return value;
}

} // namespace

std::array<uint8_t, TOKEN_BYTES> TokenDigest(std::string_view token)
{
    std::array<uint8_t, TOKEN_BYTES> digest{};
    for (uint32_t lane = 0; lane < 4; ++lane) {
        uint32_t hash = 2166136261u ^ (0x9e3779b9u * (lane + 1));
        for (char character : token) {
            const uint8_t value = static_cast<uint8_t>(character);
            hash ^= static_cast<uint32_t>(value + lane);
            hash *= 16777619u;
        }
        WriteU32(digest.data() + static_cast<size_t>(lane) * 4, hash);
    }
    return digest;
}

std::vector<uint8_t> BuildPacket(const PacketMetadata &metadata,
    const std::array<uint8_t, TOKEN_BYTES> &token, const uint8_t *payload, size_t payloadSize)
{
    if (payloadSize > std::numeric_limits<uint16_t>::max() ||
        (payloadSize > 0 && payload == nullptr)) {
        return {};
    }

    std::vector<uint8_t> packet(HEADER_BYTES + payloadSize);
    std::memcpy(packet.data(), "SMX1", MAGIC_BYTES);
    packet[VERSION_OFFSET] = PROTOCOL_VERSION;
    packet[STREAM_OFFSET] = metadata.streamId;
    WriteU16(packet.data() + FLAGS_OFFSET, metadata.flags);
    WriteU32(packet.data() + SEQUENCE_OFFSET, metadata.sequence);
    WriteU64(packet.data() + TIMESTAMP_OFFSET, metadata.timestamp);
    WriteU16(packet.data() + PAYLOAD_LENGTH_OFFSET, static_cast<uint16_t>(payloadSize));
    std::copy(token.begin(), token.end(), packet.begin() + TOKEN_OFFSET);
    if (payloadSize > 0) {
        std::memcpy(packet.data() + HEADER_BYTES, payload, payloadSize);
    }
    return packet;
}

bool ParsePacket(const uint8_t *data, size_t size,
    const std::array<uint8_t, TOKEN_BYTES> &expectedToken, PacketView &view)
{
    view = {};
    if (data == nullptr || size < HEADER_BYTES ||
        std::memcmp(data, "SMX1", MAGIC_BYTES) != 0 ||
        data[VERSION_OFFSET] != PROTOCOL_VERSION ||
        !std::equal(expectedToken.begin(), expectedToken.end(), data + TOKEN_OFFSET)) {
        return false;
    }

    const size_t payloadSize = ReadU16(data + PAYLOAD_LENGTH_OFFSET);
    if (payloadSize != size - HEADER_BYTES) {
        return false;
    }

    view.metadata = {
        data[STREAM_OFFSET],
        ReadU16(data + FLAGS_OFFSET),
        ReadU32(data + SEQUENCE_OFFSET),
        ReadU64(data + TIMESTAMP_OFFSET),
    };
    view.payload = data + HEADER_BYTES;
    view.payloadSize = payloadSize;
    return true;
}

} // namespace sonicmux::smx1
