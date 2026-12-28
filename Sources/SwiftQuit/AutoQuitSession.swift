import Foundation

/// A true AX window identity (or a synthetic one in isolated tests).
struct AutoQuitWindowID: Hashable {
    let token: AnyHashable
}

/// A nonempty list can block quitting without safely establishing a real
/// document window. Unknown is deliberately distinct from a verified empty list.
enum AutoQuitWindowObservation: Equatable {
    case unknown
    case empty
    case blocked
    case observed(Set<AutoQuitWindowID>)
}

enum AutoQuitWindowEvent {
    case destroyed(AutoQuitWindowID)
    case created
    case restored
    case invalidated
}

/// Session evidence is armed only by verified, watched, real windows. A
/// destruction event is necessary to move that evidence into a one-shot
/// request; an empty poll or an old historical window alone is insufficient.
struct AutoQuitSession {
    private enum Phase: Equatable {
        case armed(Set<AutoQuitWindowID>)
        case closing(UUID)
    }
    private var phases: [AutoQuitProcessIdentity: Phase] = [:]
    private var pending = AutoQuitPendingTokens()

    mutating func observe(_ identity: AutoQuitProcessIdentity, _ observation: AutoQuitWindowObservation) {
        for old in Array(phases.keys) where old.pid == identity.pid && old != identity { invalidate(old) }
        switch observation {
        case .observed(let windows) where !windows.isEmpty:
            invalidate(identity)
            phases[identity] = .armed(windows)
        case .empty:
            if case .closing = phases[identity] { return }
            invalidate(identity)
        case .blocked, .unknown, .observed:
            invalidate(identity)
        }
    }

    mutating func destroyed(_ identity: AutoQuitProcessIdentity, window: AutoQuitWindowID) -> UUID? {
        guard case .armed(var windows) = phases[identity], windows.remove(window) != nil else { return nil }
        if !windows.isEmpty {
            phases[identity] = .armed(windows)
            return nil
        }
        let token = UUID()
        phases[identity] = .closing(token)
        pending.insert(pid: identity.pid, token: token)
        return token
    }

    func isArmed(_ identity: AutoQuitProcessIdentity) -> Bool {
        if case .armed = phases[identity] { return true }
        return false
    }

    func isPending(_ identity: AutoQuitProcessIdentity, token: UUID) -> Bool {
        phases[identity] == .closing(token)
    }

    mutating func claim(_ identity: AutoQuitProcessIdentity, token: UUID) -> Bool {
        guard isPending(identity, token: token), pending.claim(pid: identity.pid, token: token) else { return false }
        phases.removeValue(forKey: identity) // consume even if normal terminate is refused
        return true
    }

    mutating func invalidate(_ identity: AutoQuitProcessIdentity) {
        if case .closing = phases.removeValue(forKey: identity) { pending.cancel(pid: identity.pid) }
    }

    mutating func retain(_ identities: Set<AutoQuitProcessIdentity>) {
        for old in Array(phases.keys) where !identities.contains(old) { invalidate(old) }
    }

    mutating func reset() { phases.removeAll(); pending.cancelAll() }
}
