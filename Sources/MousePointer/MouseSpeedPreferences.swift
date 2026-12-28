import Foundation

/// Versioned speed split. The v1 key remains untouched for recovery/history.
struct MouseSpeedPreferences: Equatable {
    static let key = "mousePointerSpeedV2"
    static let legacyKey = "mousePointerSpeed"
    let accelerated: Double
    let tracking: Double

    static func load(from defaults: UserDefaults) -> Self {
        if let saved = defaults.dictionary(forKey: key),
           (saved["version"] as? Int) == 2,
           let accelerated = saved["accelerated"] as? Double, accelerated.isFinite,
           let tracking = saved["tracking"] as? Double, tracking.isFinite {
            return Self(accelerated: LinearMousePointerMath.clamp(accelerated, to: 0...1),
                        tracking: LinearMousePointerMath.clamp(tracking, to: 0...40))
        }

        let legacy = defaults.object(forKey: legacyKey) as? Double
        let old = legacy.flatMap { $0.isFinite ? $0 : nil } ?? 1.0
        // Old accelerated speed was a per-device resolution divisor. A global
        // normalized speed cannot preserve every old device's resolution; use
        // upstream's 400 reference, and never overwrite the original multiplier.
        let referenceResolution = LinearMousePointerMath.clamp(400 / max(0.1, old), to: 10...1995)
        let normalized = LinearMousePointerMath.clamp(
            LinearMousePointerMath.pointerSpeed(fromPointerResolution: referenceResolution), to: 0...1)
        let migrated = Self(accelerated: normalized, tracking: LinearMousePointerMath.clamp(old, to: 0.1...3))
        // A fresh installation need not write preferences just for loading.
        // Migrate legacy installs at most once. Do not overwrite future/unknown versions.
        if legacy != nil, defaults.object(forKey: key) == nil { migrated.save(to: defaults) }
        return migrated
    }

    func save(to defaults: UserDefaults) {
        guard accelerated.isFinite, tracking.isFinite else { return }
        if defaults.object(forKey: Self.key) != nil,
           defaults.dictionary(forKey: Self.key)?["version"] as? Int != 2 { return }
        defaults.set(["version": 2,
                      "accelerated": LinearMousePointerMath.clamp(accelerated, to: 0...1),
                      "tracking": LinearMousePointerMath.clamp(tracking, to: 0...40)], forKey: Self.key)
    }
}
