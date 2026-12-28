import Foundation
import Combine
import Cocoa
import CoreGraphics
import ServiceManagement

@MainActor
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()
    
    private let defaults: UserDefaults
    private let liveEffects: Bool
    private let loginItem: LoginItemActions?
    
    // MARK: - 1. General & System Settings
    @Published public private(set) var launchAtLoginMessage: String?
    @Published private(set) var staleLoginItemRegistered = false
    
    @Published public var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: "launchAtLogin")
            guard let loginItem else { return }
            do {
                try loginItem.setEnabled(launchAtLogin)
                refreshLoginItemStatus()
            } catch {
                refreshLoginItemStatus()
                launchAtLoginMessage = L10n.format("Başlangıç ayarı değiştirilemedi: %@", String(describing: error.localizedDescription))
                print("[WinMac] LaunchAtLogin error: \(error.localizedDescription)")
            }
        }
    }

    func refreshLoginItemStatus() {
        guard let loginItem else { return }
        let status = loginItem.status()
        launchAtLoginMessage = LoginItemStatus.message(status, requested: launchAtLogin)
        staleLoginItemRegistered = !launchAtLogin && LoginItemStatus.isRegistered(status)
    }

    /// Repair an observed mismatch without first turning login launch on.
    /// The same-bundle SMAppService adapter is the only affected service.
    func removeStaleLoginItem() {
        guard !launchAtLogin, let loginItem, LoginItemStatus.isRegistered(loginItem.status()) else {
            refreshLoginItemStatus()
            return
        }
        do {
            try loginItem.setEnabled(false)
            refreshLoginItemStatus()
        } catch {
            refreshLoginItemStatus()
            launchAtLoginMessage = L10n.format("Başlangıç kaydı bırakılamadı: %@", String(describing: error.localizedDescription))
        }
    }
    
    // MARK: - 2. Window Snapping
    @Published public var windowSnapEnabled: Bool {
        didSet {
            defaults.set(windowSnapEnabled, forKey: "windowSnapEnabled")
            if liveEffects { FeatureRuntime.shared.refreshPreferences() }
        }
    }
    @Published public var aeroSnapEnabled: Bool {
        didSet { defaults.set(aeroSnapEnabled, forKey: "aeroSnapEnabled") }
    }
    @Published public var dragToSnapEnabled: Bool {
        didSet {
            defaults.set(dragToSnapEnabled, forKey: "dragToSnapEnabled")
            if liveEffects { FeatureRuntime.shared.refreshPreferences() }
        }
    }
    @Published public var snapShortcutsEnabled: Bool {
        didSet {
            defaults.set(snapShortcutsEnabled, forKey: "snapShortcutsEnabled")
            if liveEffects { FeatureRuntime.shared.refreshPreferences() }
        }
    }
    @Published public var snapWindowGaps: Double {
        didSet { defaults.set(snapWindowGaps, forKey: "snapWindowGaps") }
    }
    
    // MARK: - 3. SwiftQuit (Auto Termination)
    @Published public var swiftQuitEnabled: Bool {
        didSet {
            defaults.set(swiftQuitEnabled, forKey: "swiftQuitEnabled")
            if liveEffects { FeatureRuntime.shared.refreshPreferences() }
        }
    }
    @Published public var swiftQuitDelaySeconds: Int {
        didSet { defaults.set(swiftQuitDelaySeconds, forKey: "swiftQuitDelaySeconds"); if liveEffects { SwiftQuitEngine.shared.preferencesChanged() } }
    }
    @Published private(set) var quitProtectionMessage: String?
    @Published public private(set) var swiftQuitExcludedApps: [String]
    @Published private(set) var swiftQuitProtection: AutoQuitProtectionPolicy

    private func preserveAddedProtection(_ exclusions:[String]) {
        // Safety superset only: an explicit addition is also preserved in
        // the older fallback key. Never mirror a removal to this key.
        let added=exclusions.filter { id in !swiftQuitExcludedApps.contains(where:{$0.caseInsensitiveCompare(id) == .orderedSame}) }
        guard !added.isEmpty else { return }
        var fallback=defaults.stringArray(forKey:"swiftQuitExcludedApps") ?? swiftQuitProtection.fallbackExclusions
        for id in added where !fallback.contains(where:{$0.caseInsensitiveCompare(id) == .orderedSame}) { fallback.append(id) }
        defaults.set(fallback,forKey:"swiftQuitExcludedApps")
    }

    private func applyQuitProtection(_ policy: AutoQuitProtectionPolicy, exclusions: [String]) -> Bool {
        // A single persisted record is the authority for *both* deferred
        // exact-ID consent and exclusions, so a crash between two separate
        // keys cannot arm an already-running previously protected app.
        var next = policy
        next.setExclusions(exclusions)
        preserveAddedProtection(exclusions)
        guard next.save(to:defaults) else {
            quitProtectionMessage = L10n.text("İstisna ayarı kaydedilemedi. Önceki koruma sürüyor.")
            return false
        }
        swiftQuitProtection = next
        if swiftQuitExcludedApps != exclusions { swiftQuitExcludedApps = exclusions }
        quitProtectionMessage = nil
        if liveEffects { SwiftQuitEngine.shared.preferencesChanged() }
        return true
    }

    private func runningQuitIdentities(bundleID:String) -> [AutoQuitProcessIdentity]? {
        let apps = NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame
        }
        let identities = apps.compactMap { AutoQuitProcessIdentity.make(pid:$0.processIdentifier,launchDate:$0.launchDate) }
        return identities.count == apps.count ? identities : nil
    }

    @discardableResult func removeQuitProtection(bundleID:String, name:String, now:Date = Date(),
                                                   observedRunning: [AutoQuitProcessIdentity]? = nil) -> Bool {
        guard !swiftQuitProtection.malformed,
              AutoQuitSafety.isExcluded(bundleID:bundleID,name:name,exclusions:Set(swiftQuitExcludedApps),protection:swiftQuitProtection),
              !AutoQuitSafety.isSystemProtected(bundleID) else { return false }
        let running = liveEffects ? runningQuitIdentities(bundleID:bundleID) : (observedRunning ?? [])
        var next = swiftQuitProtection
        let consent = liveEffects ? max(now,Date()) : now
        guard let running, next.removeProtection(bundleID:bundleID,at:consent,running:running) else {
            quitProtectionMessage = L10n.text("Uygulamanın mevcut oturumu doğrulanamadı. İstisna korunuyor.")
            return false
        }
        let remaining = swiftQuitExcludedApps.filter { $0.caseInsensitiveCompare(bundleID) != .orderedSame }
        return applyQuitProtection(next,exclusions:remaining)
    }

    @discardableResult func addQuitProtection(bundleID:String) -> Bool {
        guard !swiftQuitProtection.malformed, AutoQuitProtectionPolicy.validID(bundleID), !AutoQuitSafety.isSystemProtected(bundleID),
              !swiftQuitExcludedApps.contains(where:{$0.caseInsensitiveCompare(bundleID) == .orderedSame}) else { return false }
        var next=swiftQuitProtection
        next.restoreProtection(bundleID:bundleID)
        return applyQuitProtection(next,exclusions:swiftQuitExcludedApps+[bundleID])
    }

    // MARK: - 4. Windows Shortcuts
    @Published public var ctrlToCmdRemapEnabled: Bool {
        didSet {
            defaults.set(ctrlToCmdRemapEnabled, forKey: "ctrlToCmdRemapEnabled")
            if liveEffects {
                CtrlToCmdMapper.shared.featureToggled(enabled: ctrlToCmdRemapEnabled)
                FeatureRuntime.shared.refreshPreferences()
            }
        }
    }
    @Published public var excludedAppsForCtrl: [String] {
        didSet {
            defaults.set(excludedAppsForCtrl, forKey: "excludedAppsForCtrl")
            if liveEffects { CtrlToCmdMapper.shared.reset() }
        }
    }
    
    // MARK: - 5. Mouse Pointer Control
    @Published public var mousePointerEnabled: Bool {
        didSet {
            defaults.set(mousePointerEnabled, forKey: "mousePointerEnabled")
            if liveEffects { FeatureRuntime.shared.refreshPreferences() }
        }
    }
    @Published public var mousePointerDisableAccel: Bool {
        didSet {
            defaults.set(mousePointerDisableAccel, forKey: "mousePointerDisableAccel")
            if liveEffects { MousePointerEngine.shared.syncFromSettings() }
        }
    }
    /// Cursor acceleration in accelerated mode (0...40).
    @Published public var mousePointerAcceleration: Double {
        didSet {
            defaults.set(mousePointerAcceleration, forKey: "mousePointerAcceleration")
            if liveEffects { MousePointerEngine.shared.syncFromSettings() }
        }
    }
    /// Original v1 multiplier retained for migration/compatibility only.
    public let mousePointerSpeed: Double
    @Published public var mousePointerNormalizedSpeed: Double {
        didSet { persistMouseSpeed(); if liveEffects { MousePointerEngine.shared.syncFromSettings() } }
    }
    @Published public var mousePointerTrackingSpeed: Double {
        didSet { persistMouseSpeed(); if liveEffects { MousePointerEngine.shared.syncFromSettings() } }
    }

    private func persistMouseSpeed() {
        MouseSpeedPreferences(accelerated: mousePointerNormalizedSpeed,
                              tracking: mousePointerTrackingSpeed).save(to: defaults)
    }
    @Published var scrollPreferences: ScrollPreferences {
        didSet { scrollPreferences.save(to: defaults); if liveEffects { EventTapManager.shared.cancelScrollMotion() } }
    }

    @Published var screenCaptureShortcut: CaptureShortcut? {
        didSet { CaptureShortcut.save(screenCaptureShortcut, to: defaults) }
    }

    // MARK: - Initializer
    init(defaults: UserDefaults = .standard, loginItem: LoginItemActions? = nil) {
        self.defaults = defaults
        self.liveEffects = defaults === UserDefaults.standard
        self.loginItem = loginItem ?? (defaults === UserDefaults.standard ? .system : nil)
        self.launchAtLogin = defaults.object(forKey: "launchAtLogin") as? Bool ?? false
        self.screenCaptureShortcut = CaptureShortcut.load(defaults)
        
        // Rectangle
        self.windowSnapEnabled = FeatureDefaults.windowSnapEnabled(defaults)
        self.aeroSnapEnabled = defaults.object(forKey: "aeroSnapEnabled") as? Bool ?? true
        self.dragToSnapEnabled = defaults.object(forKey: "dragToSnapEnabled") as? Bool ?? true
        self.snapShortcutsEnabled = defaults.object(forKey: "snapShortcutsEnabled") as? Bool ?? true
        self.snapWindowGaps = defaults.object(forKey: "snapWindowGaps") as? Double ?? 0.0
        
        // SwiftQuit
        self.swiftQuitEnabled = defaults.object(forKey: "swiftQuitEnabled") as? Bool ?? false
        self.swiftQuitDelaySeconds = defaults.object(forKey: "swiftQuitDelaySeconds") as? Int ?? 2
        let protection = AutoQuitProtectionPolicy.load(defaults)
        self.swiftQuitProtection = protection
        self.swiftQuitExcludedApps = protection.explicitExclusions ?? defaults.stringArray(forKey:"swiftQuitExcludedApps") ?? protection.fallbackExclusions

        // Windows Shortcuts
        self.ctrlToCmdRemapEnabled = FeatureDefaults.keyboardEnabled(defaults)
        self.excludedAppsForCtrl = defaults.stringArray(forKey: "excludedAppsForCtrl") ?? KeyboardRemapPolicy.defaultTerminalIDs
        
        // Mouse Pointer Control (off by default; disabling accel is the common use)
        self.mousePointerEnabled = defaults.object(forKey: "mousePointerEnabled") as? Bool ?? false
        self.mousePointerDisableAccel = defaults.object(forKey: "mousePointerDisableAccel") as? Bool ?? true
        let storedAcceleration = defaults.object(forKey: "mousePointerAcceleration") as? Double ?? 0.6875
        self.mousePointerAcceleration = storedAcceleration.isFinite
            ? LinearMousePointerMath.clamp(storedAcceleration, to: LinearMousePointerMath.accelerationRange) : 0.6875
        self.mousePointerSpeed = defaults.object(forKey: MouseSpeedPreferences.legacyKey) as? Double ?? 1.0
        let speed = MouseSpeedPreferences.load(from: defaults)
        self.mousePointerNormalizedSpeed = speed.accelerated
        self.mousePointerTrackingSpeed = speed.tracking
        self.scrollPreferences = ScrollPreferences.load(from: defaults)
    }
}
