import Foundation
import CoreFoundation

/// A global preference set; each HID service keeps its own original values.
struct GlobalMousePreferences {
    let speed: Double
    let trackingSpeed: Double
    let acceleration: Double
    let disableAcceleration: Bool
}

@MainActor
struct LiveMouseService {
    let id: UInt64
    /// Retained service-client identity. Never stored on disk. The production
    /// adapter compares CF identity as PointerDevice compares its client.
    let identity: AnyObject
    let accelerationType: String?
    let io: MousePropertyIO
}

@MainActor
struct LiveMouseInventory {
    let selection: MouseDeviceSelection
    let presentIDs: Set<UInt64>
    let services: [UInt64: LiveMouseService]
}

/// WinMac-specific transactional adaptation of PointerKit's per-client device
/// inventory. A single failed service never gates the other service writes.
@MainActor
final class GlobalMouseController {
    private struct Entry {
        let identity: AnyObject
        let transaction = MouseWriteTransaction()
        var result: MouseTransactionResult = .restored
    }
    private var entries: [UInt64: Entry] = [:]
    private(set) var serviceResults: [UInt64: MouseTransactionResult] = [:]

    struct Summary: Equatable {
        var applied = 0
        var unsupported = 0
        var failed = 0
        var restoreFailed = 0
        var trackingLimited = 0

        var hasProblem: Bool { unsupported > 0 || failed > 0 || restoreFailed > 0 }
    }

    var retainedServiceIDs: Set<UInt64> { Set(entries.keys) }

    private func markRestorePending(_ id: UInt64) {
        // A later enable must restore the owned baseline first, not treat a
        // failed disable/unknown inventory as an ordinary applied override.
        entries[id]?.result = .rollbackFailed
        serviceResults[id] = .rollbackFailed
    }

    func reconcile(inventory: LiveMouseInventory?, preferences: GlobalMousePreferences?) -> Summary {
        var summary = Summary()
        guard let inventory else {
            // A failed enumeration is not proof of detachment. Keep baselines.
            for id in Array(entries.keys) { markRestorePending(id) }
            summary.restoreFailed = entries.count
            return summary
        }

        serviceResults = serviceResults.filter { inventory.presentIDs.contains($0.key) }
        for id in Array(entries.keys) {
            if !inventory.presentIDs.contains(id) {
                // The live registry service has gone away. Its baseline must
                // never be handed to a reconnected/reused ID.
                entries.removeValue(forKey: id)
            }
        }
        let ids = Set(entries.keys).union(inventory.services.keys)
        for id in ids.sorted() {
            guard inventory.selection.contains(id), let service = inventory.services[id] else {
                // Still present, but no longer classified safely (e.g. duplicate
                // ID or a touchpad). Never write it; surface pending restore.
                if entries[id] != nil { markRestorePending(id); summary.restoreFailed += 1 }
                continue
            }
            if let entry = entries[id], !CFEqual(entry.identity, service.identity) {
                // A different service handle without an observed detach is
                // ambiguous. Don't transfer the baseline or recapture an override.
                markRestorePending(id)
                summary.restoreFailed += 1
                continue
            }
            if preferences == nil {
                guard let entry = entries[id] else { continue }
                if entry.transaction.restore(service: id, io: service.io) == .restored {
                    entries.removeValue(forKey: id)
                    serviceResults[id] = .restored
                } else { markRestorePending(id); summary.restoreFailed += 1 }
                continue
            }
            guard let preferences else { continue }
            var entry = entries[id] ?? Entry(identity: service.identity)
            if entry.result == .rollbackFailed {
                guard entry.transaction.restore(service: id, io: service.io) == .restored else {
                    serviceResults[id] = .rollbackFailed
                    summary.restoreFailed += 1
                    continue
                }
                entry = Entry(identity: service.identity)
            }
            guard let original = entry.transaction.originalValues(service: id, io: service.io),
                  let target = MousePointerPlan.make(original: original, accelerationType: service.accelerationType,
                    speed: preferences.speed, trackingSpeed: preferences.trackingSpeed, acceleration: preferences.acceleration,
                    disableAcceleration: preferences.disableAcceleration) else {
                if entry.transaction.restore(service: id, io: service.io) == .restored {
                    entries.removeValue(forKey: id)
                    serviceResults[id] = .unsupported
                    summary.unsupported += 1
                } else {
                    serviceResults[id] = .rollbackFailed
                    entry.result = .rollbackFailed
                    entries[id] = entry
                    summary.restoreFailed += 1
                }
                continue
            }
            entry.result = entry.transaction.apply(service: id, io: service.io, target: target.target, refreshAcceleration: target.refreshAcceleration)
            serviceResults[id] = entry.result
            switch entry.result {
            case .applied:
                entries[id] = entry
                summary.applied += 1
                if target.mode == .unacceleratedFallback { summary.trackingLimited += 1 }
            case .unsupported:
                if entry.transaction.restore(service: id, io: service.io) == .restored {
                    entries.removeValue(forKey: id); summary.unsupported += 1
                } else {
                    entry.result = .rollbackFailed; serviceResults[id] = .rollbackFailed; entries[id] = entry; summary.restoreFailed += 1
                }
            case .failed: entries.removeValue(forKey: id); summary.failed += 1
            case .rollbackFailed: entries[id] = entry; summary.restoreFailed += 1
            case .restored: entries.removeValue(forKey: id)
            }
        }
        return summary
    }
}
