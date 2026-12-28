import Foundation

enum MouseProperty: CaseIterable, Hashable {
    case resolution, linear, mouseAcceleration, pointerAcceleration
}

@MainActor
protocol MousePropertyIO {
    var available: Bool { get }
    func read(_ service: UInt64, _ key: MouseProperty) -> NSNumber?
    func write(_ service: UInt64, _ key: MouseProperty, _ value: NSNumber) -> Bool
}

enum MouseTransactionResult: Equatable {
    case applied, restored, unsupported, failed, rollbackFailed
}

/// Keeps original values only for the live service. Never invents a baseline, and
/// does not overwrite a value that another actor changed after this transaction.
@MainActor
final class MouseWriteTransaction {
    private struct Record {
        let original: [MouseProperty: NSNumber]
        var lastWritten: [MouseProperty: NSNumber] = [:]
        var uncertain = false
        var refreshAcceleration: MouseProperty?
    }
    private var records: [UInt64: Record] = [:]

    /// Mode changes precede resolution and the final active acceleration
    /// write, matching the upstream pointer update order.
    private let order: [MouseProperty] = [.linear, .resolution, .mouseAcceleration, .pointerAcceleration]

    func originalValues(service: UInt64, io: MousePropertyIO) -> [MouseProperty: NSNumber]? {
        guard io.available else { return nil }
        if let record = records[service] { return record.uncertain ? nil : record.original }
        let values: [MouseProperty: NSNumber] = Dictionary(uniqueKeysWithValues: MouseProperty.allCases.compactMap {
            key in io.read(service, key).map { (key, $0) }
        })
        guard !values.isEmpty else { return nil }
        records[service] = Record(original: values)
        return values
    }

    func apply(service: UInt64, io: MousePropertyIO, target: [MouseProperty: NSNumber],
               refreshAcceleration: MouseProperty? = nil) -> MouseTransactionResult {
        if records[service]?.uncertain == true { return .rollbackFailed }
        guard let original = originalValues(service: service, io: io), !target.isEmpty,
              target.keys.allSatisfy({ original[$0] != nil }),
              var record = records[service] else { return .unsupported }
        let obsolete = Set(record.lastWritten.keys).subtracting(target.keys)
        let ownedOrTarget = Set(target.keys).union(obsolete)
        // All required reads are checked before any write. Unrelated, absent
        // properties are not prerequisites and are never changed.
        for key in ownedOrTarget {
            guard let current = io.read(service, key),
                  current == (record.lastWritten[key] ?? record.original[key]) else {
                records[service] = record
                return restore(service: service, io: io) == .restored ? .failed : .rollbackFailed
            }
        }

        if let refreshAcceleration { record.refreshAcceleration = refreshAcceleration }
        var resolutionChanged = false
        for key in order {
            let requested: NSNumber?
            if let value = target[key] { requested = value }
            else if obsolete.contains(key) { requested = record.original[key] }
            else { requested = nil }
            guard let requested else { continue }
            let force = key == refreshAcceleration && resolutionChanged
            guard let current = io.read(service, key),
                  current == (record.lastWritten[key] ?? record.original[key]) else {
                records[service] = record
                return restore(service: service, io: io) == .restored ? .failed : .rollbackFailed
            }
            if current == requested && !force { continue }
            let accepted = io.write(service, key, requested)
            let observed = io.read(service, key)
            if observed == requested {
                if requested == record.original[key] { record.lastWritten.removeValue(forKey: key) }
                else { record.lastWritten[key] = requested }
                if key == .resolution && current != requested { resolutionChanged = true }
            } else if observed != current { record.uncertain = true }
            records[service] = record
            guard accepted, observed == requested else {
                if force { record.uncertain = true; records[service] = record }
                return restore(service: service, io: io) == .restored ? .failed : .rollbackFailed
            }
        }
        records[service] = record
        return .applied
    }

    func restore(service: UInt64, io: MousePropertyIO) -> MouseTransactionResult {
        guard var record = records[service] else { return .restored }
        // A baseline with no writes needs no hardware access to release.
        if record.lastWritten.isEmpty && !record.uncertain {
            records.removeValue(forKey: service)
            return .restored
        }
        guard io.available else { return .rollbackFailed }
        var resolutionChanged = false
        for key in order {
            let force = key == record.refreshAcceleration && resolutionChanged
            guard let original = record.original[key],
                  record.lastWritten[key] != nil || force else { continue }
            guard let current = io.read(service, key) else {
                if force { record.uncertain = true }
                continue
            }
            if current == original && !force {
                record.lastWritten.removeValue(forKey: key)
                continue
            }
            guard current == (record.lastWritten[key] ?? original) || current == original else {
                // If resolution was just restored but the active acceleration
                // is externally changed, don't overwrite it to force a refresh.
                if force { record.uncertain = true }
                continue
            }
            if io.write(service, key, original), io.read(service, key) == original {
                record.lastWritten.removeValue(forKey: key)
                if key == .resolution && current != original { resolutionChanged = true }
            } else if force {
                record.uncertain = true
            }
        }
        if record.lastWritten.isEmpty && !record.uncertain {
            records.removeValue(forKey: service)
            return .restored
        }
        records[service] = record
        return .rollbackFailed
    }
}
