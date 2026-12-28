import Foundation

/// Scroll preferences use their own keys and do not modify pointer preferences.
struct ScrollPreferences: Equatable {
    var speed: Double = 1
    var inverted: Bool = false
    var duration: Double = 0.2

    private enum Key {
        static let speed = "scrollSpeed"
        static let inverted = "scrollInverted"
        static let duration = "scrollDuration"
    }

    static func load(from defaults: UserDefaults) -> ScrollPreferences {
        let speed = defaults.object(forKey: Key.speed) as? Double ?? 1
        let duration = defaults.object(forKey: Key.duration) as? Double ?? 0.2
        return ScrollPreferences(speed: speed.isFinite && (0.25...3).contains(speed) ? speed : 1,
                                 inverted: defaults.object(forKey: Key.inverted) as? Bool ?? false,
                                 duration: duration.isFinite && (0...1).contains(duration) ? duration : 0.2)
    }

    func save(to defaults: UserDefaults) {
        guard speed.isFinite, (0.25...3).contains(speed),
              duration.isFinite, (0...1).contains(duration) else { return }
        defaults.set(speed, forKey: Key.speed)
        defaults.set(inverted, forKey: Key.inverted)
        defaults.set(duration, forKey: Key.duration)
    }
}
