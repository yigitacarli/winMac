import Foundation

/// The native monitor and its fake transport use this same enrollment
/// policy. Observe eligible apps even with zero windows, like Swindler's
/// app/window lifecycle, without importing a second observer framework.
enum AutoQuitWindowInventory<Window> {
    case real([AutoQuitWindowID: Window])
    case protected
    case unknown
}

enum AutoQuitWindowEnrollment {
    static func inspect<Window>(
        ensureApplicationWatch: () -> Bool,
        resetWatch: () -> Void,
        registeredWindows: () -> Set<AutoQuitWindowID>,
        inventory: () -> AutoQuitWindowInventory<Window>,
        register: (AutoQuitWindowID, Window) -> Bool,
        withinBudget: () -> Bool
    ) -> AutoQuitWindowObservation {
        // Crucial ordering: register WindowCreated before querying even an
        // initially empty app. Empty is not positive window evidence.
        guard ensureApplicationWatch(), withinBudget() else {
            resetWatch()
            return .unknown
        }

        func rebuildApplicationOnly() -> Bool {
            resetWatch()
            return withinBudget() && ensureApplicationWatch() && withinBudget()
        }

        switch inventory() {
        case .unknown:
            resetWatch()
            return .unknown
        case .protected:
            if !registeredWindows().isEmpty, !rebuildApplicationOnly() { return .unknown }
            return .blocked
        case .real(let windows):
            let registered = registeredWindows()
            if windows.isEmpty {
                // If a known window vanished without a destruction callback,
                // don't manufacture zero evidence; keep watching future opens.
                if !registered.isEmpty {
                    _ = rebuildApplicationOnly()
                    return .unknown
                }
                return withinBudget() ? .empty : .unknown
            }
            if registered.contains(where: { windows[$0] == nil }), !rebuildApplicationOnly() {
                return .unknown
            }
            for (id, window) in windows where !registeredWindows().contains(id) {
                guard withinBudget(), register(id, window) else {
                    _ = rebuildApplicationOnly()
                    return .unknown
                }
            }
            guard withinBudget() else {
                _ = rebuildApplicationOnly()
                return .unknown
            }
            return .observed(Set(windows.keys))
        }
    }
}
