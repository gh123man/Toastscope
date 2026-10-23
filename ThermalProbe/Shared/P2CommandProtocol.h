#ifndef P2CommandProtocol_h
#define P2CommandProtocol_h
#include <stdint.h>
#define P2_COMMAND_PROTOCOL 1u
// Selector 1 takes [operation, parameter, value, extra, ticket]. Operation zero polls.
// Fixed size forces a memory descriptor on both ends of the DriverKit boundary.
struct P2CommandReply {
    uint32_t version, status, cameraStatus, length;
    uint64_t ticket;
    uint8_t data[64];
    uint8_t reserved[8104];
};
enum P2Operation {
    P2Poll = 0, P2DeviceInfo = 1, P2PaletteGet, P2PaletteSet,
    P2MeasurementGet, P2MeasurementSet, P2AutoShutterGet, P2AutoShutterSet,
    P2ImageGet, P2ImageSet, P2ShutterState, P2ShutterEnable, P2ShutterPosition,
    P2Calibrate, P2ShutterReference, P2SensorReference,
    P2Maximum, P2Minimum, P2Extrema, P2Point, P2Line, P2Rectangle,
    P2ZoomIn, P2ZoomOut, P2ZoomPointIn, P2ZoomPointOut,
    P2OverexposureGet, P2OverexposureSet, P2ShutterReferenceSDK
};
#endif
