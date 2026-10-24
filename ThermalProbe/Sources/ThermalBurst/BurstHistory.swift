import Foundation

/// Owner-synchronized, bounded history. Snapshot before expensive reconstruction;
/// new frames can continue arriving while a snapshot is processed.
public struct BurstHistory {
    public private(set) var frames: [BurstPlane] = []
    public let capacity: Int
    public init(capacity: Int = 8) {
        precondition((1...24).contains(capacity))
        self.capacity = capacity
    }
    /// Pin a capture to the exact displayed frame, never a newer acquisition.
    public func ending(at time: Double, sequence: Int? = nil) -> [BurstPlane] {
        guard let index = frames.lastIndex(where: { $0.time == time && (sequence == nil || $0.sequence == sequence) }) else { return [] }
        return Array(frames[...index])
    }
    public mutating func reset() { frames.removeAll(keepingCapacity: true) }
    public mutating func append(_ frame: BurstPlane) {
        if let previous = frames.last,
           previous.sequence == Int.max || frame.sequence != previous.sequence + 1 ||
           frame.time <= previous.time || frame.time - previous.time > 0.1 ||
           frame.width != previous.width || frame.height != previous.height {
            reset()
        }
        frames.append(frame)
        if frames.count > capacity { frames.removeFirst(frames.count - capacity) }
    }
}
