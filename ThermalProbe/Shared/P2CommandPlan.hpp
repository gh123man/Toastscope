#ifndef P2CommandPlan_hpp
#define P2CommandPlan_hpp
#include "P2CommandProtocol.h"
#include <string.h>
// Original codec implementing the published mailbox wire format, not vendor SDK code.
// A plan is an allowlisted transaction, never an arbitrary USB/flash request.
struct P2CommandStep {
    enum Kind { write, read, ready } kind;
    uint16_t mailbox, length;
    uint8_t data[64];
};
struct P2CommandPlan {
    P2CommandStep steps[8];
    unsigned count = 0;
    void add(P2CommandStep::Kind kind, uint16_t address, uint16_t length, const uint8_t *data = nullptr) {
        auto &s = steps[count++]; s = {}; s.kind = kind; s.mailbox = address; s.length = length;
        if (data) memcpy(s.data, data, length);
    }
    void wait() { add(P2CommandStep::ready, 0x0200, 1); }
    static void be16(uint8_t *p, uint16_t x) { p[0] = x >> 8; p[1] = x; }
    static void be32(uint8_t *p, uint32_t x) { p[0] = x >> 24; p[1] = x >> 16; p[2] = x >> 8; p[3] = x; }
    void standard(uint16_t code, uint32_t param, uint16_t length, bool reading, uint8_t value = 0) {
        uint8_t header[8] = {uint8_t(code), uint8_t(code >> 8)};
        for (unsigned i = 0; i < 4; ++i) header[2+i] = param >> (8*i);
        be16(header + 6, length);
        wait(); add(P2CommandStep::write, !reading && length ? 0x9d00 : 0x1d00, 8, header); wait();
        if (reading) add(P2CommandStep::read, 0x1d08, length);
        else if (length) { add(P2CommandStep::write, 0x1d08, 1, &value); wait(); }
    }
    void extended(uint16_t code, uint16_t p1, uint32_t p2, uint32_t p3, uint16_t readLength) {
        uint8_t header[8] = {uint8_t(code), uint8_t(code >> 8)}, tail[8] = {};
        be16(header+2,p1); be32(header+4,p2); be32(tail,p3); be32(tail+4,readLength);
        wait(); add(P2CommandStep::write, 0x9d00, 8, header);
        add(P2CommandStep::write, 0x1d08, 8, tail); wait();
        if (readLength) add(P2CommandStep::read, 0x1d10, readLength);
    }
    static bool point(uint64_t p) { return p <= UINT32_MAX && (p >> 16) >= 1 && (p >> 16) <= 256 && (p & 65535) >= 1 && (p & 65535) <= 192; }
    static bool shutterParam(uint64_t p, uint64_t v, bool writing) {
        if (p > 12 || p == 3) return false;
        if (!writing) return true;
        if (p == 0 || p == 5) return v <= 1;
        if (p == 1 || p == 2) return v >= 5 && v <= 655;
        if (p == 4 || p == 7 || p == 8) return v <= 65535;
        return v <= 655;
    }
    bool build(uint64_t op, uint64_t p, uint64_t v, uint64_t e) {
        count = 0;
        if (p > UINT32_MAX || v > UINT32_MAX || e > UINT32_MAX) return false;
        switch (op) {
        case P2DeviceInfo: {
            const uint8_t sizes[] = {8,8,8,26,4,50,48,16,4};
            if (p > 8 || v || e) return false;
            standard(0x8405,p,sizes[p],true); break;
        }
        case P2PaletteGet: case P2PaletteSet:
            if (p > 1 || e || (op == P2PaletteSet ? (v < 1 || v > 11 || v == 2) : v != 0)) return false;
            standard(op == P2PaletteGet ? 0x8409 : 0xc409,p,1,op == P2PaletteGet,v); break;
        case P2MeasurementGet: case P2MeasurementSet:
            if (p > 5 || e || (op == P2MeasurementGet && v)) return false;
            if (op == P2MeasurementSet && ((p == 0 && v > 32767) || ((p == 1 || p == 2) && (v < 230 || v > 900)) || ((p == 3 || p == 4) && (v < 1 || v > 128)) || (p == 5 && v > 1))) return false;
            extended(op == P2MeasurementGet ? 0x8514 : 0xc514,p,v,0,op == P2MeasurementGet ? 2 : 0); break;
        case P2AutoShutterGet: case P2AutoShutterSet:
            if (e || (op == P2AutoShutterGet && v) || !shutterParam(p,v,op == P2AutoShutterSet)) return false;
            extended(op == P2AutoShutterGet ? 0x8214 : 0xc214,p,v,0,op == P2AutoShutterGet ? 2 : 0); break;
        case P2ImageGet: case P2ImageSet: {
            const uint16_t max[] = {3,3,6,255,255,5,255,255,1,3};
            if (p > 9 || e || (op == P2ImageGet ? v != 0 : v > max[p])) return false;
            extended(op == P2ImageGet ? 0x8314 : 0xc314,p,v,0,op == P2ImageGet ? 2 : 0); break;
        }
        case P2OverexposureGet: case P2OverexposureSet:
            if (p > 3 || e || (op == P2OverexposureGet ? v != 0 : v > (p == 0 ? 1 : 65535))) return false;
            extended(op == P2OverexposureGet ? 0x8414 : 0xc414,p,v,0,op == P2OverexposureGet ? 2 : 0); break;
        case P2ShutterEnable: case P2ShutterPosition:
            if (p > 1 || v || e) return false;
            standard(op == P2ShutterEnable ? 0x410c : 0x420c,p,0,false); break;
        case P2Calibrate:
            if (p || v || e) return false; // B update only; no factory OOC recalibration.
            standard(0xc10d,0,0,false); break;
        case P2ShutterState: case P2ShutterReference: case P2SensorReference: case P2ShutterReferenceSDK:
            if (p || v || e) return false;
            standard(op == P2ShutterState ? 0x830c : op == P2ShutterReference ? 0x840c : op == P2ShutterReferenceSDK ? 0x890c : 0x8b0d,0,2,true); break;
        case P2Maximum: case P2Minimum: case P2Extrema:
            if (p || v || e) return false;
            extended(op == P2Maximum ? 0x8111 : op == P2Minimum ? 0x8211 : 0x8311,0,0,0,op == P2Extrema ? 12 : 2); break;
        case P2Point: case P2Line: case P2Rectangle:
            if (!point(p) || e || (op == P2Point ? v != 0 : !point(v))) return false;
            if (op == P2Rectangle && ((p >> 16) > (v >> 16) || (p & 65535) > (v & 65535))) return false;
            extended(op == P2Point ? 0x8611 : op == P2Line ? 0x8911 : 0x8c11,0,p,v,op == P2Point ? 2 : 14); break;
        case P2ZoomIn: case P2ZoomOut: case P2ZoomPointIn: case P2ZoomPointOut:
            if (p > 1 || v < 1 || v > 4 || (op >= P2ZoomPointIn ? !point(e) : e != 0)) return false;
            extended(0x0112 + (op - P2ZoomIn) * 0x100, (p << 8) | v, e, 0, 0); break;
        default: return false;
        }
        return true;
    }
};
#endif
