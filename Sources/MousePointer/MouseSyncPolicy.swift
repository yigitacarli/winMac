/// Dispatches an update only when connection monitoring is available.
enum MouseSyncPolicy {
    static func sync(enabled: Bool, monitoring: Bool,
                     deactivate: (MousePointerStatus) -> Void, apply: () -> Void) {
        if !enabled { deactivate(.disabled) }
        else if !monitoring { deactivate(.monitorUnavailable) }
        else { apply() }
    }
}
