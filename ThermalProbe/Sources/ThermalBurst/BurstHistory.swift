import Foundation

/// Owner-synchronized, bounded history. Snapshot before expensive reconstruction;
/// new frames can continue arriving while a snapshot is processed.
public struct BurstHistory {
    public private(set) var frames: [BurstPlane] = []
    public init() {}
    public mutating func reset() { frames.removeAll(keepingCapacity: true) }
    public mutating func append(_ frame: BurstPlane) {
        if let previous = frames.last,
           previous.sequence == Int.max || frame.sequence != previous.sequence + 1 ||
           frame.time <= previous.time || frame.time - previous.time > 0.1 {
            reset()
        }
        frames.append(frame)
        if frames.count > 8 { frames.removeFirst(frames.count - 8) }
    }
}
