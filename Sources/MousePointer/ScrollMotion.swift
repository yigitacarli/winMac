import Foundation

/// The real LinearMouse engine handles velocity, density, reengagement,
/// direction changes and momentum. This adapter only maps the existing
/// controls and converts floating-point output to Quartz integer points.
enum ScrollTuning {
    // At the old default, a single 36-point notch produces ~35.5 points
    // rather than ~142. Keep one fixed unit conversion (not per-gesture
    // normalization); upstream burst/rate/tail behavior remains intact.
    static let outputUnits = 0.25

    static func configuration(duration: Double) -> Scheme.Scrolling.Smoothed {
        var config = Scheme.Scrolling.Smoothed.Preset.easeInOut.defaultConfiguration
        // Preserve stored 0...1 values. This is a softness control, not
        // a promise of elapsed seconds. At .2 use the exact upstream preset.
        let distance = duration - 0.2
        config.response = Decimal(0.68 - distance * 0.5)
        config.inertia = Decimal(0.74 + distance * 0.8)
        return config
    }
}

/// Single-owner value wrapper around the reference-typed upstream engine.
/// No copying or replay of engine state.
struct ScrollMotion {
    private var engine: SmoothedScrollingEngine?
    private var parameters: Parameters?
    private var carry = 0.0
    private var lastTime: TimeInterval?
    private var lastDirection: FloatingPointSign?
    private struct Parameters: Equatable {
        let speed: Double
        let inverted: Bool
        let duration: Double
    }

    var isActive: Bool { engine?.isRunning == true }
    var hasFraction: Bool { abs(carry) > 1e-9 }

    mutating func add(_ delta: Double, speed: Double, inverted: Bool,
                      duration: TimeInterval, now: TimeInterval) -> Bool {
        guard delta.isFinite, delta != 0, abs(delta) <= 32768,
              speed.isFinite, (0.25...3).contains(speed),
              duration.isFinite, duration > 0, duration <= 1,
              now.isFinite, lastTime.map({ now >= $0 }) ?? true else { return false }
        let next = Parameters(speed: speed, inverted: inverted, duration: duration)
        if parameters != next { cancel() }
        if engine == nil {
            engine = SmoothedScrollingEngine(smoothed: .init(vertical: ScrollTuning.configuration(duration: duration)))
            parameters = next
        }
        let signed = inverted ? -delta : delta
        if lastDirection != signed.sign { carry = 0 }
        lastDirection = signed.sign
        lastTime = now
        engine?.feed(deltaX: 0, deltaY: signed, timestamp: now, inputKind: .wheel)
        return true
    }

    mutating func advance(to now: TimeInterval) -> Int {
        guard let engine, let parameters, now.isFinite, lastTime.map({ now >= $0 }) ?? true else { return 0 }
        lastTime = now
        if engine.isRunning, let emission = engine.advance(to: now) {
            let delta = emission.deltaY * ScrollTuning.outputUnits * parameters.speed
            guard delta.isFinite, abs(delta + carry) < Double(Int32.max) else { cancel(); return 0 }
            carry += delta
        }
        let output = Int(carry.rounded(.towardZero))
        carry -= Double(output)
        return output
    }

    mutating func cancel() {
        engine = nil
        parameters = nil
        carry = 0
        lastTime = nil
        lastDirection = nil
    }
}
