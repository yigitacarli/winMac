import XCTest
import SwiftUI
import AppKit
import CoreGraphics
@testable import WinMac

final class MenuBarPanelTests: XCTestCase {
    @MainActor
    func testFreshInstallHasFourOptInSwitches() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.mousePointerEnabled)
        XCTAssertFalse(settings.windowSnapEnabled)
        XCTAssertFalse(settings.swiftQuitEnabled)
        XCTAssertFalse(settings.ctrlToCmdRemapEnabled)
        XCTAssertTrue(settings.mousePointerDisableAccel)
        XCTAssertEqual(Set((defaults.persistentDomain(forName: name) ?? [:]).keys), [AutoQuitProtectionPolicy.key])
        let copy = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 8, keyDown: true))
        copy.flags = .maskControl
        XCTAssertEqual(EventTapManager.routeKeyEvent(copy, defaults: defaults, target: KeyboardTestFixture.editor,
                                                       trusted: true, layout: .ansiFixture, mapper: CtrlToCmdMapper()).flags, .maskControl)
    }

    @MainActor
    func testLegacySettingsArePreservedAndVisibilityIsIgnored() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.setPersistentDomain([
            "didMigrateToMenuBarOnly_v18": true, "showInDock": true, "showInMenuBar": false,
            "mousePointerEnabled": true, "swiftQuitEnabled": true, "dragToSnapEnabled": false,
            "snapShortcutsEnabled": true, "mousePointerSpeed": 1.75,
            "mousePointerExcludedApps": ["com.example.old-exclusion"]
        ], forName: name)
        let before = try XCTUnwrap(defaults.persistentDomain(forName: name)) as NSDictionary
        let first = AppSettings(defaults: defaults)
        XCTAssertTrue(first.mousePointerEnabled)
        XCTAssertTrue(first.windowSnapEnabled)
        XCTAssertTrue(first.swiftQuitEnabled)
        XCTAssertTrue(first.ctrlToCmdRemapEnabled) // Legacy implicit on
        XCTAssertFalse(first.dragToSnapEnabled)
        XCTAssertTrue(first.snapShortcutsEnabled)
        XCTAssertEqual(first.mousePointerSpeed, 1.75)
        let reopened = AppSettings(defaults: defaults)
        XCTAssertTrue(reopened.windowSnapEnabled)
        var after = defaults.persistentDomain(forName: name)!
        XCTAssertNotNil(after.removeValue(forKey: MouseSpeedPreferences.key))
        XCTAssertEqual(after as NSDictionary, before)

        defaults.set(false, forKey: "windowSnapEnabled")
        defaults.set(false, forKey: "ctrlToCmdRemapEnabled")
        XCTAssertFalse(AppSettings(defaults: defaults).windowSnapEnabled)
        XCTAssertFalse(AppSettings(defaults: defaults).ctrlToCmdRemapEnabled)
        XCTAssertTrue(defaults.bool(forKey: "snapShortcutsEnabled"))
    }

    @MainActor
    func testFreshInstallWithAllFeaturesOffDoesNotStartGlobalServices() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.mousePointerEnabled || settings.windowSnapEnabled ||
                       settings.swiftQuitEnabled || settings.ctrlToCmdRemapEnabled)
        var starts = 0
        let runtime = FeatureRuntime(preferences: { FeatureServicePlan(settings: settings) },
                                     change: { _, enabled in if enabled { starts += 1 } })
        runtime.setTrusted(true)
        XCTAssertEqual(starts, 0, "A trusted clean install with all features off must not start listeners")
    }

    @MainActor
    func testPausePermissionRecoveryAndShutdownAreIdempotent() {
        var starts = 0
        var stops = 0
        let runtime = FeatureRuntime(preferences: { .init(keyboard: true) }, change: { _, enabled in
            if enabled { starts += 1 } else { stops += 1 }
        })
        XCTAssertFalse(runtime.isActive)
        runtime.setTrusted(true)
        runtime.setTrusted(true)
        XCTAssertEqual(starts, 1)
        runtime.setPaused(true)
        runtime.setPaused(true)
        XCTAssertEqual(stops, 1)
        runtime.setTrusted(false)
        runtime.setTrusted(true)
        XCTAssertFalse(runtime.isActive)
        XCTAssertEqual(starts, 1)
        runtime.setPaused(false)
        runtime.setPaused(false)
        XCTAssertEqual(starts, 2)
        runtime.setTrusted(false)
        XCTAssertEqual(stops, 2)
        runtime.setTrusted(true)
        XCTAssertEqual(starts, 3)
        runtime.shutdown()
        runtime.shutdown()
        runtime.setTrusted(true)
        XCTAssertEqual(stops, 3)
        XCTAssertFalse(runtime.isActive)
    }

    @MainActor
    func testTabModelRetainsSelectionAndSnapCancelsPendingPreview() {
        let selection = PanelSelection()
        XCTAssertEqual(selection.tab, .mouse)
        XCTAssertEqual(PanelTab.allCases.map(\.title), ["Fare", "Yaslama", "Oto. Çıkış", "Klavye", "Ekran", "Genel"].map(L10n.text))
        selection.tab = .keyboard
        XCTAssertEqual(selection.tab, .keyboard)
        let priorRevision = selection.focusRevision
        selection.requestSelectedTabFocus()
        XCTAssertEqual(selection.focusRevision, priorRevision + 1)
        XCTAssertEqual(selection.tab, .keyboard)
        XCTAssertEqual(selection.move(from: .keyboard, offset: 1), .screen)
        XCTAssertEqual(selection.move(from: .screen, offset: 1), .general)
        XCTAssertEqual(selection.move(from: .general, offset: 1), .mouse)
        XCTAssertEqual(selection.move(from: .mouse, offset: -1), .general)
        let rig = SnapTestRig()
        rig.beginDrag()
        rig.moveToLeftEdge()
        XCTAssertEqual(rig.engine.currentDragSnapTarget, .leftHalf)
        let hides = rig.hidden
        rig.engine.cancelPendingDrag()
        XCTAssertNil(rig.engine.currentDragSnapTarget)
        XCTAssertEqual(rig.hidden, hides + 1)
    }

    func testClosingClickCannotReopenThePopover() {
        var gate = PanelClickGate()
        XCTAssertFalse(gate.suppressToggle(for: 10))
        gate.recordAnchorClose(event: 11)
        XCTAssertTrue(gate.suppressToggle(for: 11))
        XCTAssertFalse(gate.suppressToggle(for: 12))
        gate.recordAnchorClose(event: 14)
        XCTAssertFalse(gate.suppressToggle(for: 15))
    }

    func testQueuedEventsCannotRunAfterPauseAndResume() {
        let gate = EventTapLifecycleGate()
        _ = gate.requestRunning(true)
        let ticket = gate.runningTicket()
        XCTAssertNotNil(ticket)
        _ = gate.requestRunning(false)
        XCTAssertNil(gate.runningTicket())
        _ = gate.requestRunning(true)
        XCTAssertFalse(gate.isCurrent(ticket!))
    }

    /// Optional offscreen image capture of the actual SwiftUI panel. No windows
    /// are shown and no services are started. The test settings belong to a
    /// disposable suite; snapshots are outside the repository.
    @MainActor
    func testP1LegacyPreferencesRemainAndSnapPanelFits() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let legacy: [String: Any] = [
            "windowSnapEnabled": true, "dragToSnapEnabled": true, "snapShortcutsEnabled": true,
            "cycleRepeatedShortcuts": true, "almostMaximizePadding": 31, "snapWindowGaps": 7,
            "aeroSnapEnabled": false
        ]
        defaults.setPersistentDomain(legacy, forName: name)
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.windowSnapEnabled)
        XCTAssertEqual(settings.snapWindowGaps, 7)
        XCTAssertFalse(settings.aeroSnapEnabled)
        XCTAssertEqual(defaults.persistentDomain(forName: name)! as NSDictionary, legacy as NSDictionary)

        let selection = PanelSelection()
        selection.tab = .snap
        let path = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"]
        for scheme in [ColorScheme.light, .dark] {
            for (label, conflict, error) in [
                ("normal", false, nil as String?),
                ("native-conflict", true, nil),
                ("hotkey-conflict", false, "Yaslama kısayolu kaydedilemedi (-9876); başka bir uygulamayla çakışıyor olabilir.")
            ] {
                let status = PanelStatus(trusted: true, paused: false, mouse: .disabled, scroll: .unavailable, hotKeyError: error,
                                         nativeTilingConflict: conflict)
                let panel = SettingsPanel(settings: settings, selection: selection, status: status,
                                          openPermissions: {}, togglePause: {}, quit: {}, close: {})
                let hosting = NSHostingView(rootView: panel.environment(\.colorScheme, scheme)
                    .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.93)))
                hosting.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                let size = hosting.fittingSize
                XCTAssertEqual(size.width, 388, accuracy: 1)
                XCTAssertLessThan(size.height, 440)
                if let path {
                    hosting.setFrameSize(size)
                    hosting.layoutSubtreeIfNeeded()
                    let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
                    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("P1-\(scheme)-\(label).png"))
                }
            }
        }
    }

    @MainActor
    func testO1LegacyPreferencesRemainAndQuitPanelFits() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let original: [String: Any] = [
            "swiftQuitEnabled": true, "swiftQuitDelaySeconds": 7,
            "swiftQuitExcludedApps": ["com.apple.Music", "example.editor", "example.extremely.long.application.bundle.identifier"]
        ]
        defaults.setPersistentDomain(original, forName: name)
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.swiftQuitEnabled)
        XCTAssertEqual(settings.swiftQuitDelaySeconds, 7)
        XCTAssertEqual(settings.swiftQuitExcludedApps, original["swiftQuitExcludedApps"] as? [String])
        XCTAssertEqual(defaults.persistentDomain(forName: name)! as NSDictionary, original as NSDictionary)
        let selection = PanelSelection()
        selection.tab = .autoQuit
        let path = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"]
        for scheme in [ColorScheme.light, .dark] {
            for (label, enabled, trusted, exclusions) in [
                ("normal", true, true, [String]()),
                ("exclusions", true, true, original["swiftQuitExcludedApps"] as! [String]),
                ("no-permission", true, false, [String]()),
                ("disabled", false, true, original["swiftQuitExcludedApps"] as! [String])
            ] {
                // Disposable preference suite only; the shared engine is not running.
                defaults.set(exclusions,forKey:"swiftQuitExcludedApps")
                let settings = AppSettings(defaults:defaults)
                settings.swiftQuitEnabled = enabled
                let status = PanelStatus(trusted: trusted, paused: false, mouse: .disabled, scroll: .unavailable, hotKeyError: nil)
                let panel = SettingsPanel(settings: settings, selection: selection, status: status,
                                          openPermissions: {}, togglePause: {}, quit: {}, close: {})
                let hosting = NSHostingView(rootView: panel.environment(\.colorScheme, scheme)
                    .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.93)))
                hosting.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                let size = hosting.fittingSize
                XCTAssertEqual(size.width, 388, accuracy: 1)
                XCTAssertLessThan(size.height, 440)
                if let path {
                    hosting.setFrameSize(size)
                    hosting.layoutSubtreeIfNeeded()
                    let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
                    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("O1-\(scheme)-\(label).png"))
                }
            }
        }
        XCTAssertEqual(defaults.integer(forKey: "swiftQuitDelaySeconds"), 7)
        XCTAssertEqual(Set(defaults.persistentDomain(forName: name)!.keys), Set(original.keys))
    }

    @MainActor
    func testK1LegacyPreferencesRemainAndKeyboardPanelFits() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let original: [String: Any] = [
            "ctrlToCmdRemapEnabled": true, "excludedAppsForCtrl": ["example.terminal"],
            "ctrlBackspaceWordDelete": true, "ctrlArrowWordJump": false,
            "winLToLockEnabled": true, "ctrlShiftEscTaskManager": true,
            "winEToFileExplorer": true, "winDToShowDesktop": false
        ]
        defaults.setPersistentDomain(original, forName: name)
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.ctrlToCmdRemapEnabled)
        XCTAssertEqual(settings.excludedAppsForCtrl, ["example.terminal"])
        XCTAssertEqual(defaults.persistentDomain(forName: name)! as NSDictionary, original as NSDictionary)
        let selection = PanelSelection()
        selection.tab = .keyboard
        let path = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"]
        for scheme in [ColorScheme.light, .dark] {
            for (label, enabled, trusted) in [
                ("normal", true, true), ("no-permission", true, false), ("disabled", false, true)
            ] {
                settings.ctrlToCmdRemapEnabled = enabled
                let status = PanelStatus(trusted: trusted, paused: false, mouse: .disabled, scroll: .unavailable, hotKeyError: nil)
                let panel = SettingsPanel(settings: settings, selection: selection, status: status,
                                          openPermissions: {}, togglePause: {}, quit: {}, close: {})
                let hosting = NSHostingView(rootView: panel.environment(\.colorScheme, scheme)
                    .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.93)))
                hosting.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                let size = hosting.fittingSize
                XCTAssertEqual(size.width, 388, accuracy: 1)
                XCTAssertLessThan(size.height, 440)
                if let path {
                    hosting.setFrameSize(size)
                    hosting.layoutSubtreeIfNeeded()
                    let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
                    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("K1-\(scheme)-\(label).png"))
                }
            }
        }
        settings.ctrlToCmdRemapEnabled = true
        XCTAssertEqual(defaults.persistentDomain(forName: name)! as NSDictionary, original as NSDictionary)
    }

    @MainActor
    func testAllPanelTabsFitInBothAppearances() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.setPersistentDomain([
            "mousePointerEnabled": true, "windowSnapEnabled": true, "swiftQuitEnabled": true,
            "ctrlToCmdRemapEnabled": true,
            "swiftQuitExcludedApps": ["example.app.with.an.extremely.long.identifier", "org.example.other"]
        ], forName: name)
        let settings = AppSettings(defaults: defaults)
        let selection = PanelSelection()
        let snapshotPath = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"]
        for scheme in [ColorScheme.light, .dark] {
            for tab in PanelTab.allCases {
                selection.tab = tab
                let view = SettingsPanel(settings: settings, selection: selection,
                                         status: PanelStatus(trusted: false, paused: false,
                                                             mouse: .disabled, scroll: .unavailable,
                                                             hotKeyError: nil),
                                         openPermissions: {}, togglePause: {}, quit: {}, close: {})
                    .environment(\.colorScheme, scheme)
                    .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.93))
                let host = NSHostingView(rootView: view)
                host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                let size = host.fittingSize
                XCTAssertEqual(size.width, 388, accuracy: 1)
                XCTAssertGreaterThan(size.height, 100)
                XCTAssertLessThan(size.height, 440)
                if let snapshotPath {
                    host.frame = NSRect(origin: .zero, size: size)
                    host.layoutSubtreeIfNeeded()
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: URL(fileURLWithPath: snapshotPath).appendingPathComponent("\(scheme)-\(tab.rawValue).png"))
                }
            }
        }
    }

    @MainActor
    func testMousePanelFitsLinearFallbackAndAcceleratedStates() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let selection = PanelSelection()
        let snapshotPath = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"]
        for (disableAcceleration, unsupportedTracking, label) in [(true, false, "linear"),
            (true, true, "fallback"), (false, false, "accelerated")] {
            defaults.setPersistentDomain(["mousePointerEnabled": true, "mousePointerDisableAccel": disableAcceleration,
                MouseSpeedPreferences.key: ["version": 2, "accelerated": 0.5, "tracking": 3.0]], forName: name)
            let settings = AppSettings(defaults: defaults)
            let status = PanelStatus(trusted: true, paused: false,
                mouse: unsupportedTracking ? .limited(applied: 1, trackingLimited: 1) : .applied(1),
                scroll: .unavailable, hotKeyError: nil)
            let view = SettingsPanel(settings: settings, selection: selection, status: status,
                openPermissions: {}, togglePause: {}, quit: {}, close: {})
                .environment(\.colorScheme, .dark)
                .background(Color(white: 0.17))
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: .darkAqua)
            let size = host.fittingSize
            XCTAssertEqual(size.width, 388, accuracy: 1)
            XCTAssertLessThan(size.height, 440)
            if let snapshotPath {
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: snapshotPath).appendingPathComponent("F2-\(label).png"))
            }
        }
    }

    @MainActor
    func testScrollPanelControlsAvailabilityAndZeroSmoothing() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.setPersistentDomain(["mousePointerEnabled": true, "scrollSpeed": 1.5,
                                       "scrollDuration": 0.0, "scrollInverted": true], forName: name)
        let settings = AppSettings(defaults: defaults)
        let selection = PanelSelection()
        let path = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"]
        for (available, paused, label) in [(true, false, "ready"), (false, false, "unavailable"), (true, true, "paused")] {
            let status = PanelStatus(trusted: true, paused: paused, mouse: .applied(1),
                scroll: available ? .ready : .unavailable,
                hotKeyError: nil, scrollControlsAvailable: available)
            let view = SettingsPanel(settings: settings, selection: selection, status: status,
                openPermissions: {}, togglePause: {}, quit: {}, close: {})
                .environment(\.colorScheme, .dark).background(Color(white: 0.17))
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: .darkAqua)
            let size = host.fittingSize
            XCTAssertEqual(size.width, 388, accuracy: 1)
            XCTAssertLessThan(size.height, 440)
            XCTAssertEqual(settings.scrollPreferences.duration, 0)
            if let path {
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("F3-\(label).png"))
            }
        }
    }

    @MainActor
    func testY1FailureAndRecoveryPanelFitsInBothAppearances() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.setPersistentDomain(["windowSnapEnabled": true, "dragToSnapEnabled": true,
                                      "snapShortcutsEnabled": false, "ctrlToCmdRemapEnabled": true],
                                     forName: name)
        let settings = AppSettings(defaults: defaults)
        let selection = PanelSelection()
        let path = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"]
        for scheme in [ColorScheme.light, .dark] {
            for tab in [PanelTab.mouse, .snap, .keyboard, .general] {
                selection.tab = tab
                let view = SettingsPanel(settings: settings, selection: selection,
                    status: PanelStatus(trusted:true, paused:false,
                        mouse:.restoreFailed,
                        scroll:.unavailable,
                        hotKeyError:"Bazı yaslama kısayolları bırakılamadı.",
                        eventTapActive:false, scrollTapActive:false, mouseRestoreRetryAvailable:true),
                    openPermissions:{}, togglePause:{}, quit:{}, close:{})
                    .environment(\.colorScheme,scheme)
                    .background(scheme == .dark ? Color(white:0.17) : Color(white:0.93))
                let host = NSHostingView(rootView:view)
                host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                let size = host.fittingSize
                XCTAssertEqual(size.width,388,accuracy:1)
                XCTAssertLessThan(size.height,440)
                if let path {
                    host.frame = NSRect(origin:.zero,size:size)
                    host.layoutSubtreeIfNeeded()
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
                    host.cacheDisplay(in:host.bounds,to:bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
                    try data.write(to:URL(fileURLWithPath:path).appendingPathComponent("Y1-\(scheme)-\(tab.rawValue).png"))
                }
            }
        }
    }

    /// Full deterministic state matrix, native offscreen rendering only.
    @MainActor
    func testDesignPolishStateMatrixFitsBothAppearances() throws {
        for language in L10n.Language.allCases {
            try L10n.$languageOverride.withValue(language) {
                let path = try LocalizedFixturePath.make(language)
                try renderDesignPolishMatrix(path: path)
            }
        }
    }

    @MainActor
    private func renderDesignPolishMatrix(path: String?) throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        AutoQuitProtectionPolicy.fresh.save(to:defaults)
        defaults.set(["com.apple.Music","com.apple.mail","example.editor","example.editor2",
                      "example.really.extremely.long.application.bundle.identifier"],forKey:"swiftQuitExcludedApps")
        let settings = AppSettings(defaults:defaults)
        let selection = PanelSelection()
        // Real system application artwork where present; synthetic duplicate
        // names deliberately exercise the real generic macwindow fallback.
        func systemIcon(_ path:String)->NSImage? {
            FileManager.default.fileExists(atPath:path) ? NSWorkspace.shared.icon(forFile:path) : nil
        }
        let musicIcon=systemIcon("/System/Applications/Music.app")
        let mailIcon=systemIcon("/System/Applications/Mail.app")
        let catalog = PanelAppCatalog(lookup: { id in
            switch id.lowercased() {
            case "com.apple.music": return PanelAppInfo(id: id, name: L10n.language == .tr ? "Müzik" : "Music", icon: musicIcon, availability:.installed)
            case "com.apple.mail": return PanelAppInfo(id: id, name: "Mail", icon: mailIcon, availability:.installed)
            case "example.editor", "example.editor2": return PanelAppInfo(id: id, name: L10n.language == .tr ? "Çok Uzun Uygulama Adı" : "Very Long Application Name", icon: nil, availability:.installed)
            default: return PanelAppInfo(id: id, name: nil)
            }
        }, running: { [] })
        settings.scrollPreferences = .init(speed: 1.5, inverted: true, duration: 0)
        let states: [(String, Bool, PanelStatus)] = [
            ("off", false, PanelStatus(trusted: false, paused: false, eventTapActive: false, scrollTapActive: false, hotKeysActive: false, autoQuitActive: false)),
            ("ready", true, PanelStatus(trusted: true, paused: false, mouse: .applied(1), scroll: .ready, scrollControlsAvailable: true)),
            ("permission", true, PanelStatus(trusted: false, paused: false, mouse: .disabled, eventTapActive: false, scrollTapActive: false, hotKeysActive: false, autoQuitActive: false)),
            ("paused", true, PanelStatus(trusted: true, paused: true, mouse: .disabled, eventTapActive: false, scrollTapActive: false, hotKeysActive: false, autoQuitActive: false)),
            ("inactive", true, PanelStatus(trusted: true, paused: false, mouse: .monitorUnavailable, eventTapActive: false, scrollTapActive: false, hotKeysActive: false, autoQuitActive: false)),
            ("restore-disabled", false, PanelStatus(trusted: true, paused: false, mouse: .restoreFailed,
                hotKeyError: L10n.text("Bazı yaslama kısayolları bırakılamadı."), eventTapActive: false, scrollTapActive: false, hotKeysActive: false, autoQuitActive: false, mouseRestoreRetryAvailable: true))
        ]
        let mouseStates: [(String, PanelStatus, Bool)] = [
            ("no-device", .init(trusted: true, paused: false, mouse: .noDevice), true),
            ("unsupported", .init(trusted: true, paused: false, mouse: .unsupported, scroll: .ready, scrollControlsAvailable: true), true),
            ("limited", .init(trusted: true, paused: false, mouse: .limited(applied: 1, trackingLimited: 1), scroll: .ready, scrollControlsAvailable: true), true),
            ("output-failure", .init(trusted: true, paused: false, mouse: .applied(1), scroll: .outputFailure, scrollControlsAvailable: true), false),
            ("route-limited", .init(trusted: true, paused: false, mouse: .applied(1), scroll: .ready, scrollControlsAvailable: true, scrollRouteLimited: true), true),
            ("partial-restore", .init(trusted: true, paused: false, mouse: .partial(applied: 1, unsupported: 1, failed: 1, restoreFailed: 1, trackingLimited: 1),
                                        scroll: .outputFailure, scrollControlsAvailable: true), false)
        ]
        func render(_ title: String, _ tab: PanelTab, _ status: PanelStatus, _ scheme: ColorScheme,
                    _ contrast: ColorSchemeContrast = .standard) throws {
            selection.tab = tab
            let panel = SettingsPanel(settings: settings, selection: selection, status: status,
                openPermissions: {}, togglePause: {}, quit: {}, close: {}, appCatalog: catalog,
                accessibilityFixture: PanelAccessibilityFixture(highContrast: contrast == .increased))
                .environment(\.colorScheme, scheme)
                .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.93))
            let host = NSHostingView(rootView: panel)
            let appearanceName: NSAppearance.Name = contrast == .increased
                ? (scheme == .dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
                : (scheme == .dark ? .darkAqua : .aqua)
            host.appearance = NSAppearance(named: appearanceName)
            let size = host.fittingSize
            XCTAssertEqual(size.width, 388, accuracy: 1, title)
            XCTAssertGreaterThan(size.height, 100, title)
            XCTAssertLessThan(size.height, 510, title)
            if let path {
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("Polish-\(scheme)-\(title)-\(tab.rawValue).png"))
                if title == "ready" {
                    let one = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(ceil(size.width)),
                        pixelsHigh:Int(ceil(size.height)),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,
                        isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
                    one.size = size
                    host.cacheDisplay(in: host.bounds, to: one)
                    try XCTUnwrap(one.representation(using:.png,properties:[:])).write(to:
                        URL(fileURLWithPath:path).appendingPathComponent("Native-1x-\(scheme)-\(tab.rawValue).png"))
                }
            }
        }
        for scheme in [ColorScheme.light, .dark] {
            for (title, enabled, status) in states {
                settings.mousePointerEnabled = enabled
                settings.windowSnapEnabled = enabled
                settings.swiftQuitEnabled = enabled
                settings.ctrlToCmdRemapEnabled = enabled
                settings.mousePointerDisableAccel = true
                for tab in PanelTab.allCases { try render(title, tab, status, scheme) }
            }
            settings.mousePointerEnabled = true
            for (title, status, linear) in mouseStates {
                settings.mousePointerDisableAccel = linear
                settings.scrollPreferences.duration = status.scrollRouteLimited ? 0.2 : 0
                try render(title, .mouse, status, scheme)
                settings.scrollPreferences.duration = 0
            }
            settings.mousePointerEnabled = true
            settings.mousePointerDisableAccel = true
            let originalTracking = settings.mousePointerTrackingSpeed
            for (name, tracking) in [("tracking-1-15", 1.15), ("tracking-1-55", 1.55), ("tracking-high-37", 37.0)] {
                settings.mousePointerTrackingSpeed = tracking
                try render(name, .mouse, .init(trusted: true, paused: false, mouse: .applied(1),
                    scroll: .ready, scrollControlsAvailable: true), scheme)
                XCTAssertEqual(settings.mousePointerTrackingSpeed, tracking)
            }
            settings.mousePointerTrackingSpeed = originalTracking
            settings.windowSnapEnabled = true
            try render("native-conflict", .snap,
                       .init(trusted: true, paused: false, nativeTilingConflict: true), scheme)
            try render("hotkey-error", .snap,
                       .init(trusted: true, paused: false, hotKeyError: L10n.format("Yaslama kısayolu kaydedilemedi (%@); başka bir uygulamayla çakışıyor olabilir.", "-9876"),
                             hotKeysActive: false), scheme)
            settings.swiftQuitEnabled = true
            try render("autoquit-limited", .autoQuit,
                       .init(trusted: true, paused: false, autoQuitMonitoringLimited: true), scheme)
            settings.ctrlToCmdRemapEnabled = true
            try render("high-contrast", .keyboard, .init(trusted: true, paused: false), scheme, .increased)
            try render("keyboard-layout-limited", .keyboard,
                       .init(trusted: true, paused: false, keyboardLayoutLimited: true), scheme)
        }
        XCTAssertEqual(settings.scrollPreferences.duration, 0)
        XCTAssertEqual(settings.swiftQuitExcludedApps.count, 5)
    }

    @MainActor
    func testLegacyExclusionNativePanelShowsOnlyVerifiedApps() throws {
        let (defaults,name)=try makeDefaults()
        defer { defaults.removePersistentDomain(forName:name) }
        let saved=["net.battle.net","ru.keepcoder.Telegram","example.unavailable","com.apple.Terminal","com.apple.Music"]
        defaults.set(saved,forKey:"swiftQuitExcludedApps")
        let settings=AppSettings(defaults:defaults)
        settings.swiftQuitEnabled=true
        let selection=PanelSelection()
        selection.tab = .autoQuit
        let icon=NSImage(systemSymbolName:"app",accessibilityDescription:nil)
        let running=PanelAppInfo(id:"example.virtual",name:"Parallels",icon:icon,runtimeName:"Parallels",availability:.running)
        let catalog=PanelAppCatalog(lookup:{ id in
            switch id.lowercased() {
            case "com.apple.terminal": return .init(id:id,name:"Terminal",icon:icon,availability:.installed)
            case "com.apple.music": return .init(id:id,name:"Müzik",icon:icon,availability:.installed)
            case "example.virtual": return running
            default: return .init(id:id,name:nil)
            }
        },running:{[running]})
        let full=PanelExclusionPolicy.effectiveIDs(saved:saved,protection:settings.swiftQuitProtection,running:catalog.running())
        XCTAssertEqual(Set(catalog.rows(full).map(\.displayName)),Set(["Terminal","Müzik","Parallels"]))
        for scheme in [ColorScheme.light,.dark] {
            let panel=SettingsPanel(settings:settings,selection:selection,status:.init(trusted:true,paused:false),
                openPermissions:{},togglePause:{},quit:{},close:{},appCatalog:catalog)
                .environment(\.colorScheme,scheme)
                .background(scheme == .dark ? Color(white:0.17) : Color(white:0.93))
            let host=NSHostingView(rootView:panel)
            host.appearance=NSAppearance(named:scheme == .dark ? .darkAqua : .aqua)
            let size=host.fittingSize
            XCTAssertEqual(size.width,388,accuracy:1)
            XCTAssertLessThan(size.height,360)
            if let path=ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"] {
                host.frame=NSRect(origin:.zero,size:size)
                host.layoutSubtreeIfNeeded()
                let bitmap=try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
                host.cacheDisplay(in:host.bounds,to:bitmap)
                let data=try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
                try data.write(to:URL(fileURLWithPath:path).appendingPathComponent("L9-\(scheme)-verified-exclusions.png"))
            }
        }
        XCTAssertEqual(defaults.stringArray(forKey:"swiftQuitExcludedApps"),saved)
        XCTAssertEqual(settings.swiftQuitExcludedApps,saved)
    }

    @MainActor
    func testManualExclusionAndSmallViewportRemainBounded() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        AutoQuitProtectionPolicy.fresh.save(to:defaults)
        defaults.set(["com.apple.music", "example.editor"] +
            (0..<30).map { "example.very.long.application.identifier.\($0)" },forKey:"swiftQuitExcludedApps")
        let settings = AppSettings(defaults:defaults)
        settings.swiftQuitEnabled = true
        settings.mousePointerEnabled = true
        settings.mousePointerDisableAccel = false
        let selection = PanelSelection()
        let path = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"]
        let catalog = PanelAppCatalog(lookup: { id in
            PanelAppInfo(id: id, name: id == "com.apple.music" ? "Müzik" : nil, availability: .installed)
        }, running: { [] })
        let status = PanelStatus(trusted: true, paused: false, mouse: .partial(applied: 1, unsupported: 1, failed: 1, restoreFailed: 1, trackingLimited: 1),
                                 scroll: .outputFailure, scrollControlsAvailable: true)
        for scheme in [ColorScheme.light, .dark] {
            for visibleHeight: CGFloat in [340, 800] {
                selection.updateViewport(visibleHeight: visibleHeight)
                for tab in [PanelTab.autoQuit, .mouse] {
                    selection.tab = tab
                    let panel = SettingsPanel(settings: settings, selection: selection, status: status,
                        openPermissions: {}, togglePause: {}, quit: {}, close: {}, appCatalog: catalog,
                        addingExclusion: true, exclusion: "EXAMPLE.EDITOR", manualExclusion: true)
                        .environment(\.colorScheme, scheme)
                        .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.93))
                    let host = NSHostingView(rootView: panel)
                    host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    let size = host.fittingSize
                    XCTAssertEqual(size.width, 388, accuracy: 1)
                    XCTAssertLessThanOrEqual(size.height, selection.bodyHeightLimit + 68)
                    host.frame = NSRect(origin: .zero, size: size)
                    host.layoutSubtreeIfNeeded()
                    func scrollViews(_ view: NSView) -> [NSScrollView] {
                        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
                    }
                    if visibleHeight == 340 && tab == .mouse {
                        func descendants(_ view: NSView) -> [NSView] {
                            [view] + view.subviews.flatMap(descendants)
                        }
                        // Offscreen SwiftUI's platform scroll document may
                        // have zero frame until the window is shown, but
                        // the native scroll container and its laid-out
                        // overflow descendants must exist.
                        XCTAssertTrue(scrollViews(host).contains { scroll in
                            guard let document = scroll.documentView else { return false }
                            return abs(scroll.contentSize.height - selection.bodyHeightLimit) < 1 &&
                                descendants(document).contains { $0.frame.maxY > scroll.contentSize.height }
                        }, "Overflow belongs to a native scroll container")
                    }
                    if let path {
                        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                        host.cacheDisplay(in: host.bounds, to: bitmap)
                        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("Polish-\(scheme)-viewport-\(Int(visibleHeight))-\(tab.rawValue).png"))
                    }
                }
            }
        }
        XCTAssertEqual(settings.swiftQuitExcludedApps.count, 32)
    }

    /// One unshown native hosting view per fixture. The view receives rapid
    /// real selection-model changes; no installed app, screen/window or
    /// system preference is involved. Offscreen animation timing is not a
    /// substitute for a visible NSPopover/window-server recording.
    @MainActor
    func testRapidTabRetargetInUnshownHostingViewAndReduceMotion() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.mousePointerEnabled = true
        settings.windowSnapEnabled = true
        settings.swiftQuitEnabled = true
        settings.ctrlToCmdRemapEnabled = true
        let before = try XCTUnwrap(defaults.persistentDomain(forName: name)) as NSDictionary
        let status = PanelStatus(trusted: true, paused: false, mouse: .applied(1),
                                 scroll: .ready, scrollControlsAvailable: true)
        let catalog = PanelAppCatalog(lookup: { PanelAppInfo(id: $0, name: nil) }, running: { [] })
        let path = ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"]
        for reduced in [false, true] {
            let selection = PanelSelection()
            let panel = SettingsPanel(settings: settings, selection: selection, status: status,
                openPermissions: {}, togglePause: {}, quit: {}, close: {}, appCatalog: catalog,
                accessibilityFixture: PanelAccessibilityFixture(reduceMotion: reduced))
                .environment(\.colorScheme, .dark)
                .background(Color(white: 0.17))
            let host = NSHostingView(rootView: panel)
            host.appearance = NSAppearance(named: .darkAqua)
            func snapshot(_ title: String) throws {
                let size = host.fittingSize
                XCTAssertEqual(size.width, 388, accuracy: 1)
                XCTAssertGreaterThan(size.height, PanelRailMetrics.height)
                XCTAssertNil(host.window)
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                if let path {
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: URL(fileURLWithPath: path)
                        .appendingPathComponent("Motion-unshown-\(reduced)-\(title).png"))
                }
            }
            try snapshot("A-mouse")
            selection.tab = .snap
            XCTAssertEqual(selection.tab, .snap)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            try snapshot("B-snap")
            selection.tab = .general
            XCTAssertEqual(selection.tab, .general)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            try snapshot("C-general")
            selection.tab = .keyboard
            XCTAssertEqual(selection.tab, .keyboard)
            RunLoop.main.run(until: Date().addingTimeInterval(0.30))
            try snapshot("D-keyboard-settled")
            XCTAssertEqual(defaults.persistentDomain(forName: name)! as NSDictionary, before)
        }
    }

    /// Exercise the actual panel → NSViewRepresentable → AppSettings binding
    /// with a disposable suite. No real runtime, HID or global event posting.
    @MainActor
    func testFineTrackingPanelEntryCommitsOnlyOnReleaseToIsolatedPreferences() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.mousePointerEnabled = true
        settings.mousePointerDisableAccel = true
        settings.mousePointerTrackingSpeed = 1.15
        let before = try XCTUnwrap(defaults.persistentDomain(forName: name))
        let selection = PanelSelection()
        let panel = SettingsPanel(settings: settings, selection: selection,
            status: .init(trusted: true, paused: false, mouse: .applied(1),
                          scroll: .ready, scrollControlsAvailable: true),
            openPermissions: {}, togglePause: {}, quit: {}, close: {})
        let host = NSHostingView(rootView: panel)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        func controls(_ view: NSView) -> [FilledSliderControl] {
            (view as? FilledSliderControl).map { [$0] } ?? view.subviews.flatMap(controls)
        }
        let slider = try XCTUnwrap(controls(host).first(where: { $0.accessibilityLabel() == L10n.text("İmleç hızı") }))
        XCTAssertNil(host.window)
        XCTAssertEqual(slider.doubleValue, 1.15, accuracy: 0.000001)
        slider.feedback = {}
        let start = slider.convert(NSPoint(x: slider.bounds.midX, y: slider.bounds.midY), to: nil)
        func pointer(_ type: NSEvent.EventType, dx: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: start.x+dx, y: start.y),
                modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0.5))
        }
        slider.mouseDown(with: try pointer(.leftMouseDown, dx: 0))
        slider.mouseDragged(with: try pointer(.leftMouseDragged, dx: 35))
        XCTAssertEqual(slider.doubleValue, 1.55, accuracy: 0.000001)
        XCTAssertEqual(settings.mousePointerTrackingSpeed, 1.15, accuracy: 0.000001)
        XCTAssertEqual(defaults.persistentDomain(forName: name)! as NSDictionary, before as NSDictionary)
        slider.mouseUp(with: try pointer(.leftMouseUp, dx: 35))
        XCTAssertEqual(settings.mousePointerTrackingSpeed, 1.55, accuracy: 0.000001)
        XCTAssertEqual(MouseSpeedPreferences.load(from: defaults).tracking, 1.55, accuracy: 0.000001)
        let after = try XCTUnwrap(defaults.persistentDomain(forName: name))
        let changed = Set(before.keys).union(after.keys).filter {
            (before[$0] as? NSObject) != (after[$0] as? NSObject)
        }
        XCTAssertEqual(Set(changed), [MouseSpeedPreferences.key])
    }

    private func makeDefaults() throws -> (UserDefaults, String) {
        let name = "winmac.tests.panel.\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: name)), name)
    }
}
