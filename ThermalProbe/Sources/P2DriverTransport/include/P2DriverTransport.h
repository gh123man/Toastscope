#ifndef P2DriverTransport_h
#define P2DriverTransport_h
#include <stdint.h>
#include <stddef.h>
typedef struct {
    uint32_t status, stage, byteCount, packetErrors, malformed;
    uint64_t sequence, captured, dropped, transferErrors;
} P2TransportFrameStats;
typedef struct {
    uint32_t status, cameraStatus, length;
    uint64_t ticket;
    uint8_t data[64];
} P2TransportCommandResult;
uint32_t P2TransportOpen(uint32_t *connection);
void P2TransportClose(uint32_t connection);
uint32_t P2TransportRead(uint32_t connection, uint8_t *bytes, size_t capacity, P2TransportFrameStats *stats);
uint32_t P2TransportCommand(uint32_t connection, uint64_t operation, uint64_t parameter, uint64_t value, uint64_t extra, uint64_t ticket, P2TransportCommandResult *result);
#endif
