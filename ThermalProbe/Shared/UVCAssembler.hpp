#ifndef UVCAssembler_hpp
#define UVCAssembler_hpp
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include "P2RawProtocol.h"
// Reassemble only complete UVC frames. A damaged packet invalidates its frame.
class UVCAssembler {
    uint8_t pending[P2_RAW_BYTES];
    size_t used = 0;
    int fid = -1;
    bool damaged = true;
public:
    void reset() { used = 0; fid = -1; damaged = true; }
    void packetError() { damaged = true; }
    void consume(const uint8_t *packet, size_t length, P2RawResult &result) {
        if (length == 0) return;
        ++result.packets;
        if (length < 2 || packet[0] < 2 || packet[0] > length) {
            damaged = true; ++result.malformed; return;
        }
        int nextFID = packet[1] & 1;
        if (fid != nextFID) {
            // A FID transition also closes a frame if the camera omitted EOF.
            if (fid != -1 && !damaged && used == P2_RAW_BYTES) publish(result);
            used = 0; damaged = false; fid = nextFID;
        }
        if (packet[1] & 0x40) { damaged = true; ++result.packetErrors; }
        size_t payload = length - packet[0];
        if (!damaged) {
            if (payload > P2_RAW_BYTES - used) { damaged = true; ++result.malformed; }
            else { memcpy(pending + used, packet + packet[0], payload); used += payload; }
        }
        if (packet[1] & 2) {
            if (!damaged && used == P2_RAW_BYTES) publish(result);
            // Ignore repeated payloads under the same FID after EOF.
            damaged = true; used = 0;
        }
    }
private:
    void publish(P2RawResult &result) {
        memcpy(result.raw, pending, P2_RAW_BYTES);
        result.byteCount = P2_RAW_BYTES;
        ++result.completeFrames;
    }
};
#endif
