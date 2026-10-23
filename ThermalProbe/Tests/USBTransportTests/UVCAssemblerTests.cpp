#include "../../Shared/UVCAssembler.hpp"
#include <assert.h>
#include <vector>
#include <memory>
#include <stdio.h>
static void feed(UVCAssembler &assembler, P2RawResult &reply, int fid, bool corrupt = false) {
    size_t offset = 0;
    while (offset < P2_RAW_BYTES) {
        size_t count = P2_RAW_BYTES - offset;
        if (count > 1000) count = 1000;
        std::vector<uint8_t> packet(count + 2);
        packet[0] = 2;
        packet[1] = fid | (offset + count == P2_RAW_BYTES ? 2 : 0);
        for (size_t i = 0; i < count; ++i) packet[i + 2] = uint8_t((offset + i) * 7);
        if (corrupt && offset == 1000) assembler.packetError();
        assembler.consume(packet.data(), packet.size(), reply);
        offset += count;
    }
}
int main() {
    auto assembler = std::make_unique<UVCAssembler>();
    auto reply = std::make_unique<P2RawResult>();
    feed(*assembler, *reply, 0);
    assert(reply->completeFrames == 1 && reply->byteCount == P2_RAW_BYTES);
    for (size_t i = 0; i < P2_RAW_BYTES; ++i) assert(reply->raw[i] == uint8_t(i * 7));
    feed(*assembler, *reply, 1, true);
    assert(reply->completeFrames == 1); // USB error must discard that complete-looking frame.
    feed(*assembler, *reply, 0);
    assert(reply->completeFrames == 2); // Recover at the next FID.
    assembler->reset(); *reply = {};
    uint8_t invalid[] = {20, 0, 5};
    assembler->consume(invalid, sizeof(invalid), *reply);
    assert(reply->malformed == 1 && reply->byteCount == 0);
    uint8_t shortFrame[] = {2, 2, 4, 5};
    assembler->consume(shortFrame, sizeof(shortFrame), *reply);
    assert(reply->completeFrames == 0);
    assembler->reset();
    std::vector<uint8_t> oversized(P2_RAW_BYTES + 3, 0);
    oversized[0] = 2; oversized[1] = 2;
    assembler->consume(oversized.data(), oversized.size(), *reply);
    assert(reply->byteCount == 0 && reply->malformed == 2);
    feed(*assembler, *reply, 1);
    assert(reply->completeFrames == 1);
    // Camera error bit invalidates all bytes accumulated for that frame.
    uint8_t cameraError[] = {2, 0x40};
    assembler->consume(cameraError, sizeof(cameraError), *reply);
    feed(*assembler, *reply, 0);
    assert(reply->completeFrames == 1);
    printf("UVC assembly tests passed: exact bytes, loss rejection, bounds, recovery, camera error\n");
}
