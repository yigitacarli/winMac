import Foundation

/// Rejects queued work after the desired lifecycle state has changed.
final class EventTapLifecycleGate: @unchecked Sendable {
    struct Ticket: Equatable, Sendable {
        fileprivate let generation: UInt64
        fileprivate let running: Bool
    }

    private let lock = NSLock()
    private var running: Bool?
    private var generation: UInt64 = 0

    func requestRunning(_ wanted: Bool) -> Ticket {
        lock.withLock {
            if running != wanted {
                generation &+= 1
                running = wanted
            }
            return Ticket(generation: generation, running: wanted)
        }
    }

    func runningTicket() -> Ticket? {
        lock.withLock { running == true ? Ticket(generation: generation, running: true) : nil }
    }

    func isCurrent(_ ticket: Ticket) -> Bool {
        lock.withLock { ticket.generation == generation && ticket.running == running }
    }
}
