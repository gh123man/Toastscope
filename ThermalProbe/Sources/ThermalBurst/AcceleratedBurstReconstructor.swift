import Foundation

/// Preview policy: initialize Metal once on first use; fall back to the unchanged CPU
/// reference if setup or execution fails. Do not retry a failed GPU every camera frame.
public final class AcceleratedBurstReconstructor {
    typealias Work = ([BurstPlane]) throws -> BurstResult
    private var factory: (() throws -> Work)?
    private var gpu: Work?
    private var failureReason: String?
    private let lock = NSLock()

    public init() {
        factory = {
            let metal = try MetalBurstReconstructor()
            return { try metal.reconstruct($0) }
        }
    }
    // Failure injection exercises the same fallback policy without deliberately causing
    // GPU/device faults in the app or relying on a particular machine's capabilities.
    init(factory: @escaping () throws -> Work) { self.factory = factory }

    public func reconstruct(_ frames: [BurstPlane]) throws -> BurstResult {
        lock.lock(); defer { lock.unlock() }
        if let initialize = factory {
            factory = nil
            do { gpu = try initialize() }
            catch { failureReason = String(describing:error) }
        }
        if let execute = gpu {
            do { return try execute(frames) }
            catch let error as BurstError { throw error }
            catch { gpu = nil; failureReason = String(describing:error) }
        }
        var result = try BurstReconstructor().reconstruct(frames)
        result.backend = "CPU fallback"
        result.fallbackReason = failureReason
        return result
    }
}
