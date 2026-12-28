import Foundation

/// Registry IDs refer only to live services, never a saved device identity.
struct MouseDeviceCandidate {
    let registryID: UInt64?
    let transport: String?
    let conformsToMouse: Bool
    let conformsToTouchpad: Bool
    let isBuiltIn: Bool
    let primaryUsagePage: Int?
    let primaryUsage: Int?
}

enum MouseDeviceSelection: Equatable, Sendable {
    case none
    case unavailable
    case ambiguous
    case selected(UInt64)
    case multiple(Set<UInt64>)

    var serviceIDs: Set<UInt64> {
        switch self {
        case .selected(let id): [id]
        case .multiple(let ids): ids
        default: []
        }
    }

    /// Only explicit external mouse collections are eligible. An unrelated
    /// unknown service doesn't veto an independently verified mouse.
    static func choose(_ candidates: [MouseDeviceCandidate]) -> Self {
        var byID: [UInt64: Int] = [:]
        for candidate in candidates {
            if let id = candidate.registryID, id != 0 { byID[id, default: 0] += 1 }
        }
        var eligible = Set<UInt64>()
        var unknown = false
        for candidate in candidates {
            if candidate.conformsToTouchpad || candidate.isBuiltIn { continue }
            guard candidate.conformsToMouse,
                  candidate.primaryUsagePage == 1, candidate.primaryUsage == 2,
                  let transport = candidate.transport,
                  PointerKitMouseDiscovery.externalTransport(transport),
                  let id = candidate.registryID, id != 0, byID[id] == 1 else {
                unknown = true
                continue
            }
            eligible.insert(id)
        }
        if eligible.count == 1, let id = eligible.first { return .selected(id) }
        if !eligible.isEmpty { return .multiple(eligible) }
        return unknown ? .ambiguous : .none
    }

    func contains(_ id: UInt64) -> Bool { serviceIDs.contains(id) }
}
