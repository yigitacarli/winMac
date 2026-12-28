import Foundation
import CoreGraphics

struct AutoQuitConfiguration: Equatable {
    var enabled: Bool
    var trusted: Bool
    var exclusions: Set<String>
    var delay: TimeInterval
    var protection: AutoQuitProtectionPolicy = .legacy

    var permitsMonitoring: Bool { enabled && trusted && !protection.malformed }

    // Preserve the saved preference; bound only the actual timer input and
    // guarantee a short recheck even for the old zero-delay preference.
    var confirmationDelay: TimeInterval {
        delay.isFinite ? min(3600, max(0.1, delay)) : 2
    }
}

struct AutoQuitApplication {
    let identity: AutoQuitProcessIdentity
    var bundleID: String?
    var name: String
    var bundlePath: String?
    var regular: Bool = true
    var finishedLaunching: Bool = true
    var terminated: Bool = false
    var hidden: Bool = false
}

enum AutoQuitSafety {
    static let systemExcludedBundleIDs = Set([
        "com.apple.finder","com.apple.dock","com.apple.WindowManager",
        "com.apple.controlcenter","com.apple.notificationcenterui","com.apple.Spotlight",
        "com.apple.systempreferences","com.apple.ActivityMonitor","com.apple.loginwindow",
        "com.apple.SecurityAgent","com.winmac.app"
    ].map { $0.lowercased() })

    static let legacyProtectedBundleIDs = Set([
        "com.apple.finder", "com.apple.dock", "com.apple.WindowManager",
        "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.Spotlight",
        "com.apple.systempreferences", "com.apple.ActivityMonitor", "com.apple.loginwindow",
        "com.apple.SecurityAgent", "com.apple.Music", "com.apple.mail", "com.apple.Terminal",
        "com.apple.dt.Xcode", "com.winmac.app",
        "com.google.antigravity", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders",
        "com.cursor.Cursor", "com.sublimetext.4", "com.jetbrains.intellij",
        "com.jetbrains.pycharm", "com.jetbrains.webstorm", "com.jetbrains.rider",
        "com.jetbrains.CLion", "com.jetbrains.AppCode", "com.jetbrains.DataGrip",
        "com.jetbrains.GoLand", "com.jetbrains.RubyMine", "com.jetbrains.fleet",
        "com.googlecode.iterm2", "net.kovidgoyal.kitty", "com.github.wez.wezterm",
        "dev.warp.Warp-Stable", "io.alacritty",
        "com.riotgames.RiotGames.RiotClient", "com.riotgames.LeagueofLegends.LeagueClientUx",
        "com.riotgames.LeagueofLegends.GameClient", "com.valvesoftware.steam",
        "com.epicgames.EpicGamesLauncher", "net.battle.net", "com.ea.mac.eaapp",
        "com.tinyspeck.slackmacgap", "com.hnc.Discord", "ru.keepcoder.Telegram", "com.spotify.client"
    ].map { $0.lowercased() })

    static func isSystemProtected(_ bundleID:String) -> Bool {
        systemExcludedBundleIDs.contains(bundleID.lowercased())
    }
    static var legacyNormalBundleIDs: Set<String> { legacyProtectedBundleIDs.subtracting(systemExcludedBundleIDs) }

    static func legacyDefaultProtectionMatches(bundleID:String, name:String) -> Bool {
        let id = bundleID.lowercased(), name = name.lowercased()
        if legacyNormalBundleIDs.contains(id) { return true }
        let needles = ["riot", "league", "steam", "epicgames", "battle.net",
                       "antigravity", "jetbrains", "xcode", "vmware", "parallels", "virtualbox"]
        return needles.contains { id.contains($0) || name.contains($0) }
    }

    static func isExcluded(bundleID: String, name: String, exclusions: Set<String>,
                           protection: AutoQuitProtectionPolicy = .legacy) -> Bool {
        isSystemProtected(bundleID) || exclusions.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }) ||
            protection.isDefaultProtected(bundleID:bundleID,name:name)
    }

    /// Safe candidates may be queued at launch before the process is
    /// finished/old enough. No AX enrollment or termination until eligible.
    static func isEnrollmentCandidate(_ app: AutoQuitApplication, ownPID: Int32,
                                      config: AutoQuitConfiguration) -> Bool {
        guard config.permitsMonitoring, app.identity.pid != ownPID,
              app.regular, !app.terminated, !app.hidden,
              let bundleID = app.bundleID, !bundleID.isEmpty,
              let path = app.bundlePath, path.hasSuffix(".app"),
              !path.hasPrefix("/System/Library/CoreServices/") else { return false }
        return !isExcluded(bundleID: bundleID, name: app.name, exclusions: config.exclusions, protection: config.protection) &&
            !config.protection.isDeferred(bundleID:bundleID, launchDate:app.identity.launchDate, pid:app.identity.pid)
    }

    static func isEligible(_ app: AutoQuitApplication, ownPID: Int32, config: AutoQuitConfiguration,
                           now: Date, launchGrace: TimeInterval = 4) -> Bool {
        isEnrollmentCandidate(app, ownPID: ownPID, config: config) && app.finishedLaunching &&
            now.timeIntervalSince(app.identity.launchDate) >= launchGrace
    }

    enum WindowClassification: Equatable {
        case real, protected, unknown
    }

    /// A known dialog/minimized/full-screen window protects the app without
    /// being armable. Missing attributes are not a known zero or normal window.
    static func classifyWindow(owner: Int32, expected: Int32, role: String?, subrole: String?,
                               minimized: Bool?, modal: Bool?, attachedDialog: Bool?,
                               fullScreen: Bool?, size: CGSize?) -> WindowClassification {
        guard owner == expected, let role, let subrole else { return .unknown }
        guard role == "AXWindow", subrole == "AXStandardWindow" else { return .protected }
        if minimized == true || modal == true || attachedDialog == true || fullScreen == true { return .protected }
        guard minimized == false, modal == false, attachedDialog == false, fullScreen == false,
              let size, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return .unknown }
        return .real
    }

    static func isRealWindow(owner: Int32, expected: Int32, role: String?, subrole: String?,
                             minimized: Bool?, modal: Bool?, attachedDialog: Bool?, size: CGSize?,
                             fullScreen: Bool? = false) -> Bool {
        classifyWindow(owner: owner, expected: expected, role: role, subrole: subrole,
                       minimized: minimized, modal: modal, attachedDialog: attachedDialog,
                       fullScreen: fullScreen, size: size) == .real
    }

    static func hasAttachedDialog(roles: [String]?) -> Bool? {
        roles.map { $0.contains { ["AXSheet", "AXWindow", "AXDialog"].contains($0) } }
    }

    static func mayTerminate(_ observation: AutoQuitWindowObservation) -> Bool { observation == .empty }
}
