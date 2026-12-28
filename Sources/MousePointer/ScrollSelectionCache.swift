/// A selection is usable only for the latest fully monitored HID topology.
struct ScrollSelectionCache {
    private(set) var generation: UInt64 = 0
    private(set) var selection: MouseDeviceSelection = .unavailable

    @discardableResult
    mutating func invalidate() -> UInt64 {
        generation &+= 1
        selection = .unavailable
        return generation
    }

    func canRefresh(for ticket: UInt64, monitoringAvailable: Bool) -> Bool {
        monitoringAvailable && ticket == generation
    }

    @discardableResult
    mutating func update(_ selection: MouseDeviceSelection, for ticket: UInt64) -> Bool {
        guard ticket == generation else { return false }
        self.selection = selection
        return true
    }
}
