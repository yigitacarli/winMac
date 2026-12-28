import Foundation

/// Existing installs preserve their entire prior effective exclusions
/// (including name-based defaults). Only an explicit exact bundle-ID
/// removal authorizes a future process incarnation.
struct AutoQuitProtectionPolicy: Codable, Equatable {
    struct DeferredProcess: Codable, Equatable {
        let pid: Int32
        let launchDate: Date
    }
    static let key = "swiftQuitProtectionPolicyV1"
    static let legacyFallbackExclusions = ["com.apple.Music", "com.apple.mail", "com.google.antigravity",
        "com.riotgames.RiotGames.RiotClient", "com.riotgames.LeagueofLegends.LeagueClientUx"]
    static let freshExclusions = ["com.apple.Music", "com.apple.mail", "com.apple.Terminal"]
    let version: Int
    let legacyCompatibility: Bool
    let malformed: Bool
    private(set) var allowAfter: [String: Date] = [:]
    private(set) var deferredProcesses: [String: [DeferredProcess]] = [:]
    private(set) var explicitExclusions: [String]?
    init(legacyCompatibility: Bool, malformed: Bool = false) {
        version = 1; self.legacyCompatibility = legacyCompatibility; self.malformed = malformed
    }
    static let legacy = Self(legacyCompatibility: true)
    static let fresh = Self(legacyCompatibility: false)
    static let invalid = Self(legacyCompatibility:true,malformed:true)

    // Only actual winMac-specific keys; no Cocoa/generic preference or
    // installed-app heuristics. Old installations are not silently migrated.
    private static let preexistingKeys = [
        "swiftQuitEnabled","swiftQuitExcludedApps","swiftQuitDelaySeconds",
        "didMigrateToMenuBarOnly_v18","windowSnapEnabled","dragToSnapEnabled","snapShortcutsEnabled",
        "mousePointerEnabled","mousePointerDisableAccel","mousePointerSpeed","mousePointerSpeedV2","mousePointerAcceleration",
        "scrollSpeed","scrollInverted","scrollDuration","aeroSnapEnabled","snapWindowGaps","showInDock","showInMenuBar",
        "ctrlToCmdRemapEnabled","excludedAppsForCtrl","launchAtLogin","screenCaptureShortcutV1"
    ]
    static func load(_ defaults: UserDefaults) -> Self {
        if let data = defaults.data(forKey:key) {
            guard let value = try? JSONDecoder().decode(Self.self,from:data),
                  value.version == 1, !value.malformed,
                  value.allowAfter.isEmpty || value.explicitExclusions != nil,
                  value.allowAfter.allSatisfy({ validID($0.key) && $0.key == $0.key.lowercased() &&
                      !AutoQuitSafety.isSystemProtected($0.key) && $0.value.timeIntervalSinceReferenceDate.isFinite }),
                  value.deferredProcesses.allSatisfy({ id, records in
                      value.allowAfter[id] != nil && records.count <= 128 &&
                          records.allSatisfy { $0.pid > 0 && $0.launchDate.timeIntervalSinceReferenceDate.isFinite }
                  }),
                  Set(value.allowAfter.keys) == Set(value.deferredProcesses.keys) else {
                return .invalid // never monitor with incomplete authoritative protection
            }
            return value
        }
        if defaults.object(forKey:key) != nil { return .invalid }
        let persisted: [String: Any]?
        if defaults === UserDefaults.standard, let domain=Bundle.main.bundleIdentifier {
            persisted=defaults.persistentDomain(forName:domain) ?? [:]
        } else { persisted=nil }
        let hasLegacyKeys = preexistingKeys.contains { k in
            if let persisted { return persisted[k] != nil }
            return defaults.object(forKey:k) != nil
        }
        if hasLegacyKeys { return .legacy }
        // A truly fresh installation must remember this distinction before
        // another feature writes its first preference.
        let value = Self.fresh
        if let data = try? JSONEncoder().encode(value) { defaults.set(data,forKey:key) }
        return value
    }

    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 255 && id.contains(".") &&
            id.unicodeScalars.allSatisfy { CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_").contains($0) }
    }
    var fallbackExclusions: [String] { legacyCompatibility ? Self.legacyFallbackExclusions : Self.freshExclusions }
    func isDefaultProtected(bundleID: String, name: String) -> Bool {
        legacyCompatibility && allowAfter[bundleID.lowercased()] == nil &&
            AutoQuitSafety.legacyDefaultProtectionMatches(bundleID:bundleID,name:name)
    }
    func isDeferred(bundleID: String, launchDate: Date?, pid: Int32? = nil) -> Bool {
        let id=bundleID.lowercased()
        guard let consent = allowAfter[id] else { return false }
        guard let launchDate, launchDate.timeIntervalSinceReferenceDate.isFinite, let pid, pid > 0 else { return true }
        if deferredProcesses[id]?.contains(where:{$0.pid == pid && $0.launchDate == launchDate}) == true { return true }
        return launchDate <= consent
    }
    mutating func removeProtection(bundleID:String, at consent:Date, running:[AutoQuitProcessIdentity] = []) -> Bool {
        guard !malformed, Self.validID(bundleID), consent.timeIntervalSinceReferenceDate.isFinite,
              !AutoQuitSafety.isSystemProtected(bundleID), running.count <= 128,
              running.allSatisfy({$0.pid > 0 && $0.launchDate.timeIntervalSinceReferenceDate.isFinite}) else { return false }
        let id=bundleID.lowercased()
        // Protect actual identities and monotonically cover their launch
        // stamps even if the wall clock moved backwards before consent.
        allowAfter[id] = max(consent,running.map(\.launchDate).max() ?? consent)
        deferredProcesses[id] = running.map { DeferredProcess(pid:$0.pid,launchDate:$0.launchDate) }
        return true
    }
    mutating func restoreProtection(bundleID:String) {
        allowAfter.removeValue(forKey:bundleID.lowercased())
        deferredProcesses.removeValue(forKey:bundleID.lowercased())
    }
    mutating func setExclusions(_ ids:[String]) { explicitExclusions = ids }
    @discardableResult func save(to defaults:UserDefaults) -> Bool {
        guard !malformed, let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data,forKey:Self.key)
        return true
    }
}
