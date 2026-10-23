#ifndef P2FrameQueue_hpp
#define P2FrameQueue_hpp
#include "P2RawProtocol.h"
#include <string.h>
// All access is serialized on the driver's default dispatch queue.
// Bound memory and drop oldest frames when the app is suspended or too slow.
class P2FrameQueue {
public:
    static constexpr unsigned Capacity = 8;
    P2RawResult entries[Capacity];
    unsigned head = 0, count = 0;
    uint64_t captured = 0, dropped = 0;
    void push(P2RawResult &frame) {
        frame.sequence = ++captured;
        if (count == Capacity) { head = (head + 1) % Capacity; --count; ++dropped; }
        memcpy(&entries[(head + count) % Capacity], &frame, sizeof(frame));
        ++count;
    }
    bool pop(P2RawResult &frame) {
        if (!count) return false;
        memcpy(&frame, &entries[head], sizeof(frame));
        head = (head + 1) % Capacity; --count;
        return true;
    }
};
#endif
