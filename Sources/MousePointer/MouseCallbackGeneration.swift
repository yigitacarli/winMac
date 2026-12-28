/// Invalidates delayed callbacks from an earlier engine lifecycle.
struct MouseCallbackGeneration {
    private(set) var current: UInt64 = 0

    mutating func invalidate() { current &+= 1 }
    func isCurrent(_ value: UInt64) -> Bool { current == value }
}
