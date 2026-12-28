import Foundation

/// New installs are opt-in. Explicit older values are kept; the previous
/// first-launch marker distinguishes installations that used implicit on defaults.
enum FeatureDefaults {
    static func keyboardEnabled(_ defaults: UserDefaults) -> Bool {
        defaults.object(forKey: "ctrlToCmdRemapEnabled") as? Bool
            ?? defaults.bool(forKey: "didMigrateToMenuBarOnly_v18")
    }

    static func windowSnapEnabled(_ defaults: UserDefaults) -> Bool {
        if let explicit = defaults.object(forKey: "windowSnapEnabled") as? Bool { return explicit }
        let legacy = defaults.bool(forKey: "didMigrateToMenuBarOnly_v18")
        let drag = defaults.object(forKey: "dragToSnapEnabled") as? Bool ?? legacy
        let shortcuts = defaults.object(forKey: "snapShortcutsEnabled") as? Bool ?? legacy
        return drag || shortcuts
    }
}
