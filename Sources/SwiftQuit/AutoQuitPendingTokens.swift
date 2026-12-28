import Foundation

/// A cancelled or replaced request cannot claim a newer request for the same PID.
struct AutoQuitPendingTokens {
    private var tokens: [Int32: UUID] = [:]
    mutating func insert(pid: Int32, token: UUID) { tokens[pid] = token }
    mutating func cancel(pid: Int32) { tokens.removeValue(forKey: pid) }
    mutating func cancelAll() { tokens.removeAll() }
    mutating func claim(pid: Int32, token: UUID) -> Bool {
        guard tokens[pid] == token else { return false }
        tokens.removeValue(forKey: pid)
        return true
    }
}
