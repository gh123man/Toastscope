#ifndef P2RawProtocol_h
#define P2RawProtocol_h
#include <stdint.h>
#define P2_RAW_BYTES (256u * 384u * 2u)
#define P2_RAW_PROTOCOL 2u
// Fixed, versioned output. No caller-provided USB requests or addresses.
struct P2RawResult {
    uint32_t version, status, stage, byteCount;
    uint32_t packets, packetErrors, malformed, completeFrames;
    uint64_t sequence;
    uint64_t capturedFrames, queueDrops, transferErrors;
    uint8_t raw[P2_RAW_BYTES];
};
#endif
