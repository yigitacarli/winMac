import Foundation

/// A PID alone can be reused by a different process.
struct AutoQuitProcessIdentity: Hashable {
    let pid: Int32
    let launchDate: Date

    static func make(pid: Int32, launchDate: Date?) -> AutoQuitProcessIdentity? {
        guard pid > 0, let launchDate else { return nil }
        return AutoQuitProcessIdentity(pid: pid, launchDate: launchDate)
    }
}
