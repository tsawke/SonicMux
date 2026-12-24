#include "smx1_protocol.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <iomanip>
#include <iostream>
#include <limits>
#include <sstream>
#include <string>
#include <vector>

namespace {

int checks = 0;
int failures = 0;

void Check(bool condition, const std::string &name)
{
    ++checks;
    if (!condition) {
        ++failures;
        std::cerr << "FAIL: " << name << '\n';
    }
}

std::string Hex(const uint8_t *data, size_t size)
{
    std::ostringstream output;
    output << std::hex << std::setfill('0');
    for (size_t index = 0; index < size; ++index) {
        output << std::setw(2) << static_cast<unsigned int>(data[index]);
    }
    return output.str();
}

uint64_t NextRandom(uint64_t &state)
{
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    return state;
}

} // namespace

int main()
{
    using sonicmux::smx1::BuildPacket;
    using sonicmux::smx1::PacketMetadata;
    using sonicmux::smx1::PacketView;
    using sonicmux::smx1::ParsePacket;
    using sonicmux::smx1::TokenDigest;

    constexpr char TOKEN[] = "sonicmux-demo-session";
    constexpr std::array<uint8_t, 9> PAYLOAD = {
        'r', 'e', 't', 'u', 'r', 'n', '.', 'v', '1'
    };
    const auto digest = TokenDigest(TOKEN);
    Check(
        Hex(digest.data(), digest.size()) == "545e6a8389855e03d7f7b9030f7e19a3",
        "token digest matches the Python and protocol fixture");

    const PacketMetadata metadata{2, 0, 0x01020304, 0x0102030405060708ULL};
    const auto packet = BuildPacket(metadata, digest, PAYLOAD.data(), PAYLOAD.size());
    const std::string expected =
        "534d5831010200000102030401020304050607080009"
        "545e6a8389855e03d7f7b9030f7e19a3"
        "72657475726e2e7631";
    Check(Hex(packet.data(), packet.size()) == expected, "packet bytes match the SMX1 wire fixture");

    PacketView parsed{};
    Check(ParsePacket(packet.data(), packet.size(), digest, parsed), "valid packet parses");
    Check(parsed.metadata.streamId == metadata.streamId, "stream ID round-trips");
    auto flagged = packet;
    flagged[6] = 0xa1;
    flagged[7] = 0xb2;
    Check(ParsePacket(flagged.data(), flagged.size(), digest, parsed) &&
        parsed.metadata.flags == 0xa1b2, "flags parse in network byte order");
    Check(parsed.metadata.sequence == metadata.sequence, "sequence round-trips in network byte order");
    Check(parsed.metadata.timestamp == metadata.timestamp, "timestamp round-trips in network byte order");
    Check(parsed.payloadSize == PAYLOAD.size() &&
        std::equal(PAYLOAD.begin(), PAYLOAD.end(), parsed.payload), "payload view round-trips");

    auto malformed = packet;
    malformed[0] = 'X';
    Check(!ParsePacket(malformed.data(), malformed.size(), digest, parsed), "bad magic is rejected");
    malformed = packet;
    malformed[4] = 2;
    Check(!ParsePacket(malformed.data(), malformed.size(), digest, parsed), "bad version is rejected");
    malformed = packet;
    malformed[20] = 0;
    malformed[21] = 8;
    Check(!ParsePacket(malformed.data(), malformed.size(), digest, parsed), "bad payload length is rejected");
    Check(!ParsePacket(packet.data(), packet.size() - 1, digest, parsed), "truncated packet is rejected");
    malformed = packet;
    malformed.push_back(0);
    Check(!ParsePacket(malformed.data(), malformed.size(), digest, parsed), "trailing bytes are rejected");

    const auto wrongDigest = TokenDigest("wrong-session");
    Check(!ParsePacket(packet.data(), packet.size(), wrongDigest, parsed), "wrong token is rejected");
    Check(!ParsePacket(nullptr, 0, digest, parsed), "null packet is rejected");

    const auto emptyPacket = BuildPacket(PacketMetadata{}, digest, nullptr, 0);
    Check(emptyPacket.size() == sonicmux::smx1::HEADER_BYTES &&
        ParsePacket(emptyPacket.data(), emptyPacket.size(), digest, parsed) &&
        parsed.payloadSize == 0, "zero-length payload is supported");

    const uint8_t byte = 0;
    Check(BuildPacket(PacketMetadata{}, digest, nullptr, 1).empty(), "null non-empty payload is rejected");
    Check(BuildPacket(PacketMetadata{}, digest, &byte,
        static_cast<size_t>(std::numeric_limits<uint16_t>::max()) + 1).empty(),
        "payload larger than uint16 is rejected");

    bool stressOk = true;
    uint64_t randomState = 0x534d583120260726ULL;
    for (size_t iteration = 0; iteration < 20000 && stressOk; ++iteration) {
        const size_t payloadSize = static_cast<size_t>(NextRandom(randomState) % 2049);
        std::vector<uint8_t> randomPayload(payloadSize);
        for (uint8_t &item : randomPayload) {
            item = static_cast<uint8_t>(NextRandom(randomState));
        }
        const PacketMetadata randomMetadata{
            static_cast<uint8_t>(NextRandom(randomState)),
            static_cast<uint16_t>(NextRandom(randomState)),
            static_cast<uint32_t>(NextRandom(randomState)),
            NextRandom(randomState),
        };
        const auto encoded = BuildPacket(
            randomMetadata,
            digest,
            randomPayload.empty() ? nullptr : randomPayload.data(),
            randomPayload.size());
        PacketView randomView{};
        stressOk = ParsePacket(encoded.data(), encoded.size(), digest, randomView) &&
            randomView.metadata.streamId == randomMetadata.streamId &&
            randomView.metadata.flags == randomMetadata.flags &&
            randomView.metadata.sequence == randomMetadata.sequence &&
            randomView.metadata.timestamp == randomMetadata.timestamp &&
            randomView.payloadSize == randomPayload.size() &&
            std::equal(randomPayload.begin(), randomPayload.end(), randomView.payload);
    }
    for (size_t iteration = 0; iteration < 50000 && stressOk; ++iteration) {
        auto mutated = packet;
        const size_t mutations = 1 + static_cast<size_t>(NextRandom(randomState) % 4);
        for (size_t index = 0; index < mutations; ++index) {
            const size_t offset = static_cast<size_t>(NextRandom(randomState) % mutated.size());
            mutated[offset] ^= static_cast<uint8_t>(1u << (NextRandom(randomState) % 8));
        }
        if (iteration % 3 == 0) {
            mutated.resize(static_cast<size_t>(NextRandom(randomState) % (packet.size() + 8)));
        }
        PacketView randomView{};
        if (ParsePacket(mutated.data(), mutated.size(), digest, randomView)) {
            stressOk = randomView.payload == mutated.data() + sonicmux::smx1::HEADER_BYTES &&
                randomView.payloadSize == mutated.size() - sonicmux::smx1::HEADER_BYTES;
        }
    }
    Check(stressOk, "70000 deterministic valid and malformed packet iterations are memory-safe");

    std::cout << "SMX1_NATIVE_TESTS checks=" << checks << " failures=" << failures << '\n';
    return failures == 0 ? 0 : 1;
}
