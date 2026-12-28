import Foundation

/// Pure event policy; the platform adapter must prove the source independently.
struct ScrollCoordinator {
    struct Configuration: Equatable, Sendable {
        var enabled: Bool
        var speed: Double
        var inverted: Bool
        var duration: TimeInterval
    }
    enum Decision: Equatable { case passThrough, consumed }
    private var motion = ScrollMotion()
    var isActive: Bool { motion.isActive }
    private(set) var context: Context?
    struct Context: Equatable {
        let serviceID: UInt64
        let targetApplication: String
    }

    @discardableResult
    mutating func reconcile(context current: Context?) -> Bool {
        guard let context, context != current else { return false }
        cancel()
        return true
    }

    mutating func input(delta: Double, eligibility: ScrollEligibility, context next: Context?,
                        configuration: Configuration, now: TimeInterval) -> Decision {
        // Synthetic output must pass through without cancelling the motion that made it.
        if eligibility.generatedByWinMac { return .passThrough }
        guard configuration.enabled, eligibility.mayTransform,
              let next, next.serviceID == eligibility.sourceServiceID,
              !next.targetApplication.isEmpty else {
            cancel()
            return .passThrough
        }
        if context != next { cancel() }
        guard motion.add(delta, speed: configuration.speed, inverted: configuration.inverted,
                         duration: configuration.duration, now: now) else {
            cancel()
            return .passThrough
        }
        context = next
        return .consumed
    }

    mutating func advance(now: TimeInterval, context current: Context?, enabled: Bool) -> Int {
        guard enabled, let current, current == context else { cancel(); return 0 }
        let delta = motion.advance(to: now)
        return delta
    }

    mutating func cancel() { motion.cancel(); context = nil }
}
