import AppKit
import Foundation

/// Presentation only: saved preferences and effective support are distinct.
enum PanelAvailability: Equatable {
    case available, permissionRequired, paused, inactive
}

struct PanelStatus {
    let trusted: Bool
    let paused: Bool
    var mouse: MousePointerStatus = .disabled
    var scroll: ScrollOutputStatus.State = .unavailable
    var hotKeyError: String? = nil
    var scrollControlsAvailable = false
    var scrollRouteLimited = false
    var nativeTilingConflict = false
    var eventTapActive = true
    var scrollTapActive = true
    var hotKeysActive = true
    var autoQuitActive = true
    var autoQuitMonitoringLimited = false
    var keyboardLayoutLimited = false
    var mouseRestoreRetryAvailable = false
    var screenCapturePermitted = false
    var screenCaptureBusy = false
    var captureEditorSuspended = false
    var screenCaptureError: String? = nil
    var captureHotKeyActive = false
    var captureHotKeyError: String? = nil

    var screenCaptureAvailable: Bool { screenCapturePermitted && !paused && !screenCaptureBusy }

    var baseAvailability: PanelAvailability {
        if !trusted { return .permissionRequired }
        if paused { return .paused }
        return .available
    }

    var baseAvailable: Bool { baseAvailability == .available }
    var inputAvailability: PanelAvailability {
        baseAvailable && !eventTapActive ? .inactive : baseAvailability
    }
    var autoQuitAvailability: PanelAvailability {
        baseAvailable && !autoQuitActive ? .inactive : baseAvailability
    }
    var cursorControlsAvailable: Bool { baseAvailable && mouse.cursorControlsAvailable }
    var cursorModeEditable: Bool {
        guard baseAvailable else { return false }
        switch mouse {
        case .applied, .limited, .partial, .unsupported, .error: return true
        default: return false
        }
    }
    // Preference-only safety recovery is permitted while base access is
    // available, even if a particular service failed to start.
    var snapSettingsEditable: Bool { baseAvailable }
    var exclusionSettingsEditable: Bool { baseAvailable }
    var scrollDirectionAvailable: Bool {
        baseAvailable && scrollTapActive && scrollControlsAvailable
    }
    var scrollSpeedAvailable: Bool { scrollDirectionAvailable }
    var scrollSettingsAvailable: Bool {
        scrollDirectionAvailable && scroll == .ready
    }

    func needsRuntimeRecovery(_ plan: FeatureServicePlan) -> Bool {
        guard baseAvailable else { return false }
        let mouseUnavailable: Bool
        switch mouse {
        case .disabled, .monitorUnavailable, .unavailable, .error: mouseUnavailable = true
        default: mouseUnavailable = false
        }
        return (plan.mouse && (mouseUnavailable || !scrollTapActive)) ||
            (plan.snapDrag && !eventTapActive) ||
            (plan.snapShortcuts && !hotKeysActive) ||
            (plan.keyboard && !eventTapActive) ||
            (plan.autoQuit && !autoQuitActive)
    }
}

enum PanelSliderValue {
    static func quantized(_ raw: Double, range: ClosedRange<Double>, step: Double) -> Double {
        let rounded = ((raw - range.lowerBound) / step).rounded() * step + range.lowerBound
        return min(range.upperBound, max(range.lowerBound, rounded))
    }
}

enum PanelValueFormat {
    case number, multiplier, seconds, softness

    func formatted(_ value: Double) -> String {
        if (self == .seconds || self == .softness) && value == 0 { return L10n.text("Anında") }
        let number = String(format: "%.2f", locale: L10n.locale, value)
        switch self {
        case .number, .softness: return number
        case .multiplier: return "\(number)×"
        case .seconds: return L10n.format("%@ sn", String(describing: number))
        }
    }

    func accessibilityValue(_ value: Double) -> String {
        if self == .seconds && value == 0 { return L10n.text("0 saniye, anında") }
        if self == .softness && value == 0 { return L10n.text("Anında") }
        let number = String(format: "%.2f", locale: L10n.locale, value)
        switch self {
        case .number, .softness: return number
        case .multiplier: return L10n.format("%@ kat", String(describing: number))
        case .seconds: return L10n.format("%@ saniye", String(describing: number))
        }
    }
}

enum PanelAppAvailability { case unavailable, installed, running }

struct PanelAppInfo: Identifiable {
    let id: String
    let name: String?
    var icon: NSImage? = nil
    /// Only running app names are authoritative for runtime name-based protection.
    var runtimeName: String = ""
    var systemPath = false
    var availability: PanelAppAvailability = .unavailable

    var isAvailable: Bool { availability != .unavailable }
    var displayName: String { name ?? id }
    // Exact verified installed bundle metadata may reveal a name-only
    // legacy protection before launch. Runtime name wins when available.
    var protectionMatchName:String {
        if !runtimeName.isEmpty { return runtimeName }
        return availability == .installed ? (name ?? ""):""
    }
    var permanentlyProtected: Bool {
        AutoQuitSafety.isSystemProtected(id) || systemPath
    }
    var accessibilityName: String { name.map { "\($0), \(id)" } ?? id }
}

@MainActor
struct PanelAppCatalog {
    var lookup: (String) -> PanelAppInfo
    var running: () -> [PanelAppInfo]
    var lookupMany: (([String]) -> [PanelAppInfo])? = nil

    func rows(_ ids: [String]) -> [PanelAppInfo] {
        (lookupMany?(ids) ?? ids.map(lookup)).filter(\.isAvailable)
    }

    static let system = PanelAppCatalog(lookup: { id in
        resolve(id, running: NSWorkspace.shared.runningApplications)
    }, running: {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard !app.isTerminated, app.activationPolicy == .regular, let id = app.bundleIdentifier else { return nil }
            return PanelAppInfo(id: id, name: app.localizedName, icon: app.icon, runtimeName: app.localizedName ?? "",
                                systemPath: app.bundleURL?.path.hasPrefix("/System/Library/CoreServices/") == true, availability: .running)
        }
    }, lookupMany: { ids in
        let running = NSWorkspace.shared.runningApplications
        return ids.map { resolve($0, running: running) }
    })

    private final class CachedMetadata: NSObject {
        let name: String?
        let icon: NSImage?
        let systemPath: Bool
        let url: URL?
        let resolved = Date()
        init(name: String?, icon: NSImage?, systemPath: Bool = false, url: URL? = nil) {
            self.name = name; self.icon = icon; self.systemPath = systemPath; self.url = url
        }
    }

    /// Bounded, short-lived installed-app metadata only. Runtime name and
    /// permanent safety are always re-evaluated from current process identity.
    private static let installedCache: NSCache<NSString, CachedMetadata> = {
        let cache = NSCache<NSString, CachedMetadata>()
        cache.countLimit = 64
        return cache
    }()

    // Check only the exact LaunchServices result, never walk user directories.
    static func verifiedBundle(at url: URL, matching id: String) -> Bundle? {
        guard url.isFileURL, url.pathExtension.caseInsensitiveCompare("app") == .orderedSame,
              FileManager.default.fileExists(atPath: url.path),
              let bundle = Bundle(url: url),
              bundle.bundleIdentifier?.caseInsensitiveCompare(id) == .orderedSame else { return nil }
        return bundle
    }

    static func invalidateInstalledMetadata() { installedCache.removeAllObjects() }

    private static func resolve(_ id: String, running: [NSRunningApplication]) -> PanelAppInfo {
        if let app = running.first(where: { !$0.isTerminated && $0.bundleIdentifier?.caseInsensitiveCompare(id) == .orderedSame }) {
            return PanelAppInfo(id: id, name: app.localizedName, icon: app.icon, runtimeName: app.localizedName ?? "",
                                systemPath: app.bundleURL?.path.hasPrefix("/System/Library/CoreServices/") == true, availability: .running)
        }
        let key = id.lowercased() as NSString
        if let cached = installedCache.object(forKey: key), Date().timeIntervalSince(cached.resolved) < 60 {
            if let url = cached.url {
                if verifiedBundle(at:url, matching:id) != nil {
                    return PanelAppInfo(id:id,name:cached.name,icon:cached.icon,systemPath:cached.systemPath,availability:.installed)
                }
                installedCache.removeObject(forKey:key)
            } else { return PanelAppInfo(id:id,name:nil) }
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
              let bundle = verifiedBundle(at:url, matching:id) else {
            installedCache.setObject(CachedMetadata(name:nil,icon:nil),forKey:key)
            return PanelAppInfo(id:id,name:nil)
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let systemPath = url.path.hasPrefix("/System/Library/CoreServices/")
        installedCache.setObject(CachedMetadata(name:name,icon:icon,systemPath:systemPath,url:url),forKey:key)
        return PanelAppInfo(id:id,name:name,icon:icon,systemPath:systemPath,availability:.installed)
    }
}

enum PanelExclusionRejection: Equatable {
    case empty, invalidID, alreadyExcluded, permanentlyProtected, unavailable

    var message: String? {
        switch self {
        case .empty: nil
        case .invalidID: L10n.text("Geçerli bir uygulama kimliği gir.")
        case .alreadyExcluded: L10n.text("Zaten hariç.")
        case .permanentlyProtected: L10n.text("Her zaman korunur.")
        case .unavailable: L10n.text("Uygulama bulunamadı.")
        }
    }
}

enum PanelExclusionPolicy {
    static func uniqueIDs(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0.lowercased()).inserted }
    }

    static func effectiveIDs(saved:[String], protection:AutoQuitProtectionPolicy, running:[PanelAppInfo], verifiedCandidates:[PanelAppInfo] = []) -> [String] {
        let defaults = AutoQuitSafety.legacyNormalBundleIDs.sorted().filter {
            protection.isDefaultProtected(bundleID:$0,name:"")
        }
        let dynamic = (running + verifiedCandidates.filter(\.isAvailable)).filter {
            protection.isDefaultProtected(bundleID:$0.id,name:$0.protectionMatchName)
        }.map(\.id)
        return uniqueIDs(saved + defaults + dynamic)
    }

    static func rejection(_ app: PanelAppInfo, to saved: [String], protection:AutoQuitProtectionPolicy? = nil) -> PanelExclusionRejection? {
        if app.id.isEmpty { return .empty }
        if !AutoQuitProtectionPolicy.validID(app.id) { return .invalidID }
        if app.permanentlyProtected { return .permanentlyProtected }
        if saved.contains(where: { $0.caseInsensitiveCompare(app.id) == .orderedSame }) { return .alreadyExcluded }
        if !app.isAvailable { return .unavailable }
        if protection?.isDefaultProtected(bundleID:app.id,name:app.protectionMatchName) == true { return .alreadyExcluded }
        return nil
    }

    static func canAdd(_ app: PanelAppInfo, to saved: [String], protection:AutoQuitProtectionPolicy? = nil) -> Bool {
        rejection(app, to: saved, protection:protection) == nil
    }

    static func hasDuplicateName(_ app: PanelAppInfo, among apps: [PanelAppInfo]) -> Bool {
        apps.contains {
            $0.id.caseInsensitiveCompare(app.id) != .orderedSame &&
            $0.displayName.caseInsensitiveCompare(app.displayName) == .orderedSame
        }
    }

    static func menuLabel(_ app: PanelAppInfo, among apps: [PanelAppInfo]) -> String {
        return hasDuplicateName(app, among: apps) ? "\(app.displayName) · \(app.id)" : app.displayName
    }

    static func removing(_ app: PanelAppInfo, from saved: [String]) -> [String] {
        guard !app.permanentlyProtected else { return saved }
        return saved.filter { $0.caseInsensitiveCompare(app.id) != .orderedSame }
    }
}

/// Presentation-only dependency for deterministic offscreen checks. Live
/// panels always use SwiftUI's system accessibility environment.
struct PanelAccessibilityFixture {
    var highContrast: Bool? = nil
    var reduceMotion: Bool? = nil
    var reduceTransparency: Bool? = nil
}

/// The live NSPopover already owns its native material, edge and shadow.
/// Offscreen fixtures remain deterministic; accessibility may require a
/// semantic opaque fill instead of revealing the native material.
enum PanelBackdropMode {
    case opaqueFixture
    case nativePopover

    func showsNativeMaterial(highContrast: Bool, reduceTransparency: Bool) -> Bool {
        self == .nativePopover && !highContrast && !reduceTransparency
    }
}

/// Fixed tab lanes do not move as the selected title changes width.
enum PanelRailMetrics {
    static let width: CGFloat = 388
    static let height: CGFloat = 62
    static let laneWidth: CGFloat = 60
    static let plateWidth: CGFloat = 29
    static let plateHeight: CGFloat = 2.5
    static let indicatorCenterY: CGFloat = 1.5
    static let focusWidth: CGFloat = 56
    static let focusHeight: CGFloat = 46
    static let selectionDuration: Double = 0.19

    static func plateOffset(for tab: PanelTab) -> CGFloat {
        CGFloat(PanelTab.allCases.firstIndex(of: tab)!) * laneWidth + (laneWidth - plateWidth) / 2
    }
}

/// App-local soft lemon: luminous control fill and separately readable
/// light-theme label/focus ink. No system accent setting is changed.
@MainActor
enum WinMacAccentPalette {
    static func color(dark: Bool) -> NSColor {
        NSColor(srgbRed:242.0/255,green:227.0/255,blue:60.0/255,alpha:1)
    }
    static func readableInk(dark:Bool) -> NSColor {
        dark ? color(dark:true) : NSColor(srgbRed:90.0/255,green:81.0/255,blue:0,alpha:1)
    }
    static func dark(_ appearance:NSAppearance) -> Bool {
        appearance.bestMatch(from:[.darkAqua,.accessibilityHighContrastDarkAqua,.aqua,.accessibilityHighContrastAqua])
            .map { $0 == .darkAqua || $0 == .accessibilityHighContrastDarkAqua } ?? false
    }
    static func color(appearance:NSAppearance) -> NSColor { color(dark:dark(appearance)) }
    // A bright native bezel needs dark label ink in both appearances.
    static func prominentColor(dark:Bool) -> NSColor { color(dark:dark) }
    static func prominentInk(dark:Bool) -> NSColor { .black }
}

/// Local theme accent for selected icons, tested against the representative
/// neutral panel surface. Small labels share the accessible accent and
/// selection has a non-color underline.
@MainActor
enum PanelRailPalette {
    static func contrast(_ first: NSColor, _ second: NSColor) -> Double {
        func luminance(_ color: NSColor) -> Double {
            guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
            func linear(_ c: CGFloat) -> Double {
                c <= 0.04045 ? Double(c / 12.92) : pow(Double((c + 0.055) / 1.055), 2.4)
            }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        }
        let a = luminance(first), b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static func readableAccent(_ accent: NSColor, primary: NSColor, dark: Bool) -> NSColor {
        let plate = NSColor(white:dark ? 0.192:0.94,alpha:1)
        for i in 0...10 {
            let candidate = accent.blended(withFraction: CGFloat(i) / 10, of: primary) ?? primary
            if contrast(candidate, plate) >= 4.5 { return candidate }
        }
        return primary
    }

    static func selectedIcon(dark: Bool, highContrast: Bool) -> NSColor {
        let name: NSAppearance.Name = highContrast
            ? (dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            : (dark ? .darkAqua : .aqua)
        guard let appearance = NSAppearance(named: name) else { return .labelColor }
        var color = NSColor.labelColor
        appearance.performAsCurrentDrawingAppearance {
            let primary = NSColor.labelColor.usingColorSpace(.sRGB)?.withAlphaComponent(1) ?? (dark ? .white : .black)
            let accent = WinMacAccentPalette.readableInk(dark:dark)
            color = highContrast ? primary : readableAccent(accent, primary: primary, dark: dark)
        }
        return color
    }
}

enum PanelInputOrigin {
    static func isPointer(_ type: NSEvent.EventType?) -> Bool {
        switch type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
             .otherMouseDown, .otherMouseUp: true
        default: false
        }
    }
}

/// Selection and keyboard focus are different. The quiet marker survives
/// Button's own focus update/action ordering until the observed focus change.
struct PanelRailFocus {
    private(set) var keyboardCue = false
    private var quietTarget: PanelTab?

    mutating func quietFocus(_ tab: PanelTab) {
        quietTarget = tab
        keyboardCue = false
    }

    mutating func keyboardInteraction() {
        quietTarget = nil
        keyboardCue = true
    }

    mutating func focusChanged(to tab: PanelTab?) {
        keyboardCue = tab != nil && tab != quietTarget
        quietTarget = nil
    }
}

/// The hardware tracking domain is unchanged; only its visual density
/// and pointer scrub sensitivity are tuned for the commonly used low range.
enum FilledSliderScale: Equatable {
    case linear, fineTracking

    func fraction(_ value: Double, in range: ClosedRange<Double>) -> Double {
        guard self == .fineTracking, range == 0...40 else {
            return FilledSliderMetrics.fraction(value, in: range)
        }
        let v = min(40, max(0, value))
        return v <= 3 ? v / 3 * 0.80 : 0.80 + (v - 3) / 37 * 0.20
    }

    /// Fine tracking changes by one actual step per four points of travel,
    /// independent of the compressed high end of the visual scale.
    func scrubDelta(points: Double, width: Double, range: ClosedRange<Double>, step: Double) -> Double {
        if self == .fineTracking { return points / 4 * step }
        guard width > 0 else { return 0 }
        return points / width * (range.upperBound - range.lowerBound)
    }
}

@MainActor
enum PanelActionPalette {
    enum Role { case pause, quit }
    static func color(_ role: Role, dark: Bool) -> NSColor {
        let rgb: (CGFloat, CGFloat, CGFloat)
        switch (role, dark) {
        case (.pause, false): rgb = (0.50, 0.33, 0.0)
        case (.pause, true): rgb = (0.85, 0.67, 0.21)
        case (.quit, false): rgb = (0.73, 0.11, 0.11)
        case (.quit, true): rgb = (1, 0.41, 0.40)
        }
        let base = NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        let tone: CGFloat = dark ? 0.30 : 0.80
        let surface = NSColor(srgbRed: tone, green: tone, blue: tone, alpha: 1)
        let primary: NSColor = dark ? .white : .black
        for i in 0...10 {
            let candidate = base.blended(withFraction: CGFloat(i) / 10, of: primary) ?? primary
            if PanelRailPalette.contrast(candidate, surface) >= 4.5 { return candidate }
        }
        return primary
    }
}

/// The actual preference domain, never a second display-only speed scale.
enum FilledSliderMetrics {
    static let trackHeight: CGFloat = 6
    static let hitHeight: CGFloat = 29
    static let radius: CGFloat = 3
    static let thumbDiameter: CGFloat = 13
    static let horizontalInset: CGFloat = 7
    static let valueWidth: CGFloat = 55
    static let valueGap: CGFloat = 9

    static func fraction(_ value: Double, in range: ClosedRange<Double>) -> Double {
        guard value.isFinite, range.upperBound > range.lowerBound else { return 0 }
        return min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
    }

    static func value(at fraction: Double, in range: ClosedRange<Double>, step: Double) -> Double {
        guard fraction.isFinite else { return range.lowerBound }
        return PanelSliderValue.quantized(range.lowerBound + min(1, max(0, fraction)) *
            (range.upperBound - range.lowerBound), range: range, step: step)
    }

    static func changed(_ next: Double, from current: Double, step: Double) -> Bool {
        // Floating point multiplication may express the same stored detent
        // infinitesimally differently (e.g. 0.3 and 0.30000000000000004).
        next.isFinite && (!current.isFinite || abs(next - current) > step * 1e-9)
    }
}

/// A small per-control gate; no repeating timer or feedback for AX, keyboard,
/// restored/default values or unchanged quantized pointer positions.
struct SliderFeedbackGate {
    static let minimumInterval: TimeInterval = 0.07
    private var lastFeedback: TimeInterval?
    private var lastValue: Double?

    mutating func beginPointerGesture() {
        // A new click may give feedback on the first changed value, but
        // preserve the time bound across quickly repeated clicks.
        lastValue = nil
    }

    mutating func shouldPlay(pointer: Bool, changed: Bool, enabled: Bool,
                            reduceMotion: Bool, now: TimeInterval, value: Double,
                            range: ClosedRange<Double>, step: Double) -> Bool {
        guard pointer, changed, enabled, !reduceMotion, now.isFinite, value.isFinite else { return false }
        if let lastFeedback, now - lastFeedback < Self.minimumInterval { return false }
        let threshold = step
        let endpoint = value == range.lowerBound || value == range.upperBound
        if let lastValue, !endpoint, abs(value - lastValue) + step * 1e-9 < threshold { return false }
        lastFeedback = now
        lastValue = value
        return true
    }
}
