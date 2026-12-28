/// Fairly spreads window queries over ticks without retaining application objects.
struct AutoQuitScanCursor {
    private var lastPID: Int32?

    mutating func next(from pids: [Int32], limit: Int) -> [Int32] {
        let ordered = Array(Set(pids)).sorted()
        guard !ordered.isEmpty, limit > 0 else { lastPID = nil; return [] }
        let start = lastPID.flatMap { last in ordered.firstIndex { $0 > last } } ?? 0
        let result = (0..<min(limit, ordered.count)).map { ordered[(start + $0) % ordered.count] }
        lastPID = result.last
        return result
    }
}
