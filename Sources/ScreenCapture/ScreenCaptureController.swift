import AppKit
import SwiftUI
import CoreGraphics
import Carbon
@preconcurrency import ScreenCaptureKit

/// Explicitly user-triggered, local-only capture. Optional registered chord, no global tap,
/// background capture, network, clipboard read or preference migration.
@MainActor
final class ScreenCaptureController: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = ScreenCaptureController()
    @Published private(set) var permitted = false
    @Published private(set) var busy = false
    @Published private(set) var editorSuspended = false
    @Published private(set) var error: String?
    private var session = CaptureSession()
    private var overlays: [CapturePanel] = []
    private var frozen: FrozenCapture?
    private var initialForeground: CaptureForegroundIdentity?
    private var editor: NSPanel?
    private var document: CaptureDocument?
    private var savePanel: NSSavePanel?
    private var saveAttempt = CaptureSaveAttempt()
    private var inFlight = false
    private var permissionTimer: Timer?
    private var activeObservers = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var captureTask: Task<Void, Never>?
    var hasActiveSession: Bool { session.phase != .idle }

    func refreshPermission() {
        permitted = CGPreflightScreenCaptureAccess()
        CaptureHotKeyManager.shared.permissionChanged(permitted)
        if !permitted, session.phase != .idle { cancel() }
    }

    func requestPermission() {
        guard session.phase == .idle, !FeatureRuntime.shared.isPaused else { return }
        permitted = CGRequestScreenCaptureAccess()
        CaptureHotKeyManager.shared.permissionChanged(permitted)
        if !permitted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    static func display(for screen: NSScreen) -> CaptureDisplay? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        return CaptureDisplay(id: number.uint32Value, frame: screen.frame, scale: screen.backingScaleFactor, rotation: CGDisplayRotation(number.uint32Value))
    }
    private func currentDisplay(_ id: CGDirectDisplayID) -> CaptureDisplay? {
        NSScreen.screens.compactMap(Self.display(for:)).first { $0.id == id }
    }

    func begin(closePanel: () -> Void) {
        refreshPermission()
        guard !IsSecureEventInputEnabled() else { error = L10n.text("Güvenli giriş etkin. Ekran görüntüsü başlatılmadı."); return }
        guard permitted, !FeatureRuntime.shared.isPaused, !inFlight, session.phase == .idle else { return }
        guard let foreground = Self.foregroundIdentity() else { error = L10n.text("Ön plandaki uygulama doğrulanamadı."); return }
        guard let ticket = session.begin(allowed: true) else { return }
        // Release our exclusive Carbon lease before any owned local UI can
        // accept typing or copy/save/undo. If native ownership could not be
        // released, do not open a partially unusable capture session.
        guard CaptureHotKeyManager.shared.setCaptureSessionActive(true) else {
            fail(L10n.text("Ekran kısayolu bırakılamadı. Yeniden dene."));return
        }
        initialForeground = foreground
        error = nil
        busy = true
        EventTapManager.shared.invalidateSnapContext()
        // Freeze exactly the display under the pointer at invocation, not
        // the complete desktop. Ordinary panel opening never calls capture.
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
              let display = Self.display(for: screen),
              let entire = CaptureRegion(display: display, from: .zero,
                 to: CGPoint(x: display.frame.width, y: display.frame.height)),
              session.advance(ticket, from: .selecting, to: .capturing) else {
            fail(L10n.text("Ekran bulunamadı veya görüntü boyutu desteklenmiyor.")); return
        }
        closePanel()
        observeActiveSession()
        inFlight = true
        captureTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.inFlight = false
                self.captureTask = nil
                self.busy = self.session.phase != .idle
                _ = CaptureHotKeyManager.shared.setCaptureSessionActive(self.busy)
            }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard self.authorized(ticket, region: entire) else { self.abortIfCurrent(ticket); return }
                guard let scDisplay = content.displays.first(where: { $0.displayID == display.id }),
                      CGFloat(scDisplay.width) == display.frame.width,
                      CGFloat(scDisplay.height) == display.frame.height else { self.fail(L10n.text("Ekran değişti. Yeniden dene.")); return }
                let ownPID = ProcessInfo.processInfo.processIdentifier
                let ownApps = content.applications.filter { $0.processID == ownPID }
                guard !ownApps.isEmpty || !content.windows.contains(where: { $0.owningApplication?.processID == ownPID }) else {
                    self.fail(L10n.text("Seçim penceresi gizlenemedi. Yeniden dene.")); return
                }
                let filter = SCContentFilter(display: scDisplay, excludingApplications: ownApps, exceptingWindows: [])
                guard abs(CGFloat(filter.pointPixelScale) - display.scale) < 0.001 else {
                    self.fail(L10n.text("Ekran ölçeği değişti. Yeniden dene.")); return
                }
                let config = SCStreamConfiguration()
                config.sourceRect = entire.sourceRect
                config.width = entire.pixelWidth; config.height = entire.pixelHeight
                config.showsCursor = false; config.capturesAudio = false
                guard self.authorized(ticket, region: entire) else { self.abortIfCurrent(ticket); return }
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                guard self.authorized(ticket, region: entire) else { self.abortIfCurrent(ticket); return }
                guard image.width == entire.pixelWidth, image.height == entire.pixelHeight else {
                    self.fail(L10n.text("Görüntü boyutu doğrulanamadı.")); return
                }
                guard self.session.advance(ticket, from: .capturing, to: .selecting) else { return }
                self.initialForeground = nil
                self.frozen = FrozenCapture(display: display, image: image)
                self.showFrozenSelection(image, display: display, ticket: ticket)
            } catch {
                if self.session.isCurrent(ticket, phase: .capturing) { self.fail(L10n.text("Ekran görüntüsü alınamadı. İzinleri kontrol edip yeniden dene.")) }
            }
        }
    }

    private func showFrozenSelection(_ image: CGImage, display: CaptureDisplay, ticket: UInt64) {
        guard let screen = NSScreen.screens.first(where: { Self.display(for: $0) == display }),
              session.isCurrent(ticket, phase: .selecting) else { fail(L10n.text("Ekran değişti.")); return }
        let overlay = CapturePanel(contentRect: display.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
        overlay.setFrame(display.frame, display: false)
        overlay.isReleasedWhenClosed = false
        overlay.isOpaque = true
        overlay.backgroundColor = .black
        overlay.hasShadow = false
        overlay.level = .popUpMenu
        overlay.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        let canvas = CaptureFrozenCanvas(display: display, image: image, selected: { [weak self] region in
            self?.select(region, ticket: ticket)
        }, cancelled: { [weak self] in self?.cancelIfCurrent(ticket) })
        overlay.contentView = canvas
        overlays.append(overlay)
        NSApp.activate(ignoringOtherApps: true)
        overlay.makeKeyAndOrderFront(nil)
        overlay.makeFirstResponder(canvas.selection)
    }

    private func select(_ region: CaptureRegion, ticket: UInt64) {
        guard session.isCurrent(ticket, phase: .selecting) else { return }
        guard permitted, CGPreflightScreenCaptureAccess(), !IsSecureEventInputEnabled(), !FeatureRuntime.shared.isPaused,
              currentDisplay(region.display.id) == region.display,
              let crop = frozen?.crop(region) else { fail(L10n.text("Ekran veya izin değişti. Yeniden dene.")); return }
        guard session.advance(ticket, from: .selecting, to: .editing) else { return }
        hideOverlays()
        frozen = nil
        showEditor(crop, region: region, ticket: ticket)
    }

    private func authorized(_ ticket: UInt64, region: CaptureRegion) -> Bool {
        !Task.isCancelled && session.isCurrent(ticket, phase: .capturing) &&
            CaptureInvocationGate.allowed(permission: CGPreflightScreenCaptureAccess(), paused: FeatureRuntime.shared.isPaused,
                secureInput: IsSecureEventInputEnabled(), expected: initialForeground, current: Self.foregroundIdentity()) &&
            currentDisplay(region.display.id) == region.display
    }
    private static func foregroundIdentity() -> CaptureForegroundIdentity? {
        guard let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated, let launch = app.launchDate else { return nil }
        return CaptureForegroundIdentity(pid: app.processIdentifier, launch: launch)
    }
    private func abortIfCurrent(_ ticket: UInt64) {
        if session.isCurrent(ticket, phase: .capturing) { fail(L10n.text("Ekran veya izin değişti. Yeniden dene.")) }
    }
    private func hideOverlays() {
        let windows = overlays
        overlays.removeAll()
        for window in windows { window.orderOut(nil); window.contentView = nil; window.close() }
    }

    private func showEditor(_ image: CGImage, region: CaptureRegion, ticket: UInt64) {
        let doc = CaptureDocument(image: image)
        document = doc
        guard let screen = NSScreen.screens.first(where: { Self.display(for: $0) == region.display }) else { fail(L10n.text("Ekran değişti.")); return }
        let visible = screen.visibleFrame
        let minimumWidth = min(490, max(360, visible.width - 40))
        let width = min(max(minimumWidth, region.sourceRect.width), max(minimumWidth, visible.width - 40))
        let minimumHeight = min(250, max(200, visible.height - 60))
        let height = min(max(minimumHeight, region.sourceRect.height + 116), max(minimumHeight, visible.height - 60))
        let window = CaptureEditorPanel(contentRect: CGRect(x: visible.midX - width/2, y: visible.midY - height/2, width: width, height: height),
                                  styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        window.title = L10n.text("Ekran görüntüsü")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.editingText = { [weak doc] in doc?.textAnchor != nil }
        window.cancelText = { [weak doc] in doc?.cancelText() }
        window.handleAction = { [weak self, weak doc] action in
            guard let self, self.session.isCurrent(ticket, phase: .editing), !self.editorSuspended else { return }
            switch action {
            case .copy: self.copy(ticket)
            case .save: self.save(ticket)
            case .cancel: self.cancelIfCurrent(ticket)
            case .undo: doc?.undo()
            }
        }
        window.contentMinSize = CGSize(width: minimumWidth, height: minimumHeight)
        editor = window
        editorSuspended = false
        updateEditor(ticket)
        window.makeKeyAndOrderFront(nil)
    }

    private func updateEditor(_ ticket: UInt64) {
        guard let document, let editor else { return }
        editor.contentView = NSHostingView(rootView: CaptureEditor(document: document,
            copy: { [weak self] in self?.copy(ticket) }, save: { [weak self] in self?.save(ticket) },
            cancel: { [weak self] in self?.cancelIfCurrent(ticket) }, saving: session.phase == .saving, error: error))
    }
    private func mayExport(_ ticket: UInt64, phase: CapturePhase) -> Bool {
        session.isCurrent(ticket, phase: phase) && !editorSuspended && document != nil && document?.textAnchor == nil &&
            CGPreflightScreenCaptureAccess() && !FeatureRuntime.shared.isPaused
    }
    private func copy(_ ticket: UInt64) {
        // An old accessible/UI callback cannot bypass an uncommitted draft
        // or close a currently suspended document.
        guard session.isCurrent(ticket, phase: .editing), !editorSuspended, document != nil, document?.textAnchor == nil else { return }
        let result = CaptureExport.perform(authorized: { self.mayExport(ticket, phase: .editing) },
            encode: { self.document?.png() }, sink: { data in
                // Explicit user action only; never read the pasteboard.
                let item = NSPasteboardItem()
                guard item.setData(data, forType: .png) else { return false }
                let board = NSPasteboard.general
                board.clearContents()
                return board.writeObjects([item])
            })
        switch result {
        case .completed, .unauthorized: cancelIfCurrent(ticket)
        case .failed: error = L10n.text("Görüntü kopyalanamadı."); updateEditor(ticket)
        }
    }

    private func save(_ ticket: UInt64) {
        guard mayExport(ticket, phase: .editing), let editor,
              session.advance(ticket, from: .editing, to: .saving) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = L10n.text("Ekran görüntüsü.png")
        panel.canCreateDirectories = true
        savePanel = panel
        let attempt = saveAttempt.begin()
        panel.beginSheetModal(for: editor) { [weak self, weak panel] response in
            MainActor.assumeIsolated {
                guard let self, self.session.isCurrent(ticket, phase: .saving),
                      self.saveAttempt.isCurrent(attempt), self.savePanel === panel else { return }
                let selectedURL = panel?.url
                self.savePanel = nil
                guard self.mayExport(ticket, phase: .saving) else { self.cancel(); return }
                if response == .OK, let url = selectedURL {
                    let result = CaptureExport.perform(authorized: { self.mayExport(ticket, phase: .saving) },
                        encode: { self.document?.png() }, sink: { data in
                            try data.write(to: url, options: .atomic)
                            return true
                        })
                    switch result {
                    case .completed, .unauthorized: self.cancel(); return
                    case .failed: self.error = L10n.text("PNG kaydedilemedi. Yeniden dene.")
                    }
                }
                _ = self.session.advance(ticket, from: .saving, to: .editing)
                self.updateEditor(ticket)
            }
        }
    }

    private func cancelIfCurrent(_ ticket: UInt64) {
        guard session.generation == ticket, session.phase != .idle else { return }
        cancel()
    }

    func cancel() {
        session.cancel()
        captureTask?.cancel()
        hideOverlays()
        frozen = nil
        initialForeground = nil
        saveAttempt.invalidate()
        let panel = savePanel
        savePanel = nil
        panel?.cancel(nil)
        let window = editor
        editor = nil
        document = nil
        editorSuspended = false
        window?.delegate = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window?.close()
        stopObservers()
        busy = inFlight
        _ = CaptureHotKeyManager.shared.setCaptureSessionActive(inFlight)
    }
    private func fail(_ message: String) { cancel(); error = message }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === editor else { return }
        editor = nil
        window.contentView = nil
        cancel()
    }
    private func observeActiveSession() {
        guard !activeObservers else { return }
        activeObservers = true
        NotificationCenter.default.addObserver(self, selector: #selector(topologyChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(lostFocus), name: NSApplication.didResignActiveNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let identity = app.flatMap { current in current.launchDate.map { CaptureForegroundIdentity(pid: current.processIdentifier, launch: $0) } }
            MainActor.assumeIsolated { self?.foregroundChanged(identity) }
        })
        workspaceObservers.append(workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceChanged() }
        })
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification] {
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sessionDeactivated() }
            })
        }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermission() }
        }
    }
    private func stopObservers() {
        permissionTimer?.invalidate(); permissionTimer = nil
        NotificationCenter.default.removeObserver(self)
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        activeObservers = false
    }
    @objc private func topologyChanged() { fail(L10n.text("Ekran yapılandırması değişti. Yeniden dene.")) }
    @objc private func lostFocus() {
        if session.phase.canSuspendEditor { suspendEditor() }
        else if session.phase != .idle { fail(L10n.text("Ekran seçimi iptal edildi. Yeniden dene.")) }
    }

    /// Menu opening never reveals a hidden crop automatically and never
    /// keeps an unconfirmed full-display snapshot. It may offer to resume
    /// an already cropped document explicitly.
    @discardableResult func prepareForMenu() -> Bool {
        if session.phase.canSuspendEditor { suspendEditor() }
        else if hasActiveSession { cancel() }
        refreshPermission()
        return editorSuspended
    }

    private func suspendEditor() {
        guard session.phase.canSuspendEditor, let editor, document != nil else { cancel(); return }
        if editorSuspended { return }
        editorSuspended = true
        if session.phase == .saving {
            // Abandon only this unconfirmed save dialog, never export on
            // deactivation. The selected crop and annotations remain.
            saveAttempt.invalidate()
            let panel = savePanel
            savePanel = nil
            _ = session.advance(session.generation, from: .saving, to: .editing)
            panel?.cancel(nil)
        }
        editor.orderOut(nil)
    }

    func resumeEditor(closePanel: () -> Void) {
        refreshPermission()
        guard editorSuspended, session.phase == .editing, permitted,
              !FeatureRuntime.shared.isPaused, let editor, document != nil else { return }
        guard !IsSecureEventInputEnabled() else { error = L10n.text("Güvenli giriş etkin. Düzenlemeyi sürdüremedin."); return }
        let ticket = session.generation
        closePanel()
        guard session.isCurrent(ticket, phase: .editing), editorSuspended,
              CGPreflightScreenCaptureAccess(), !IsSecureEventInputEnabled(), !FeatureRuntime.shared.isPaused else { return }
        error = nil
        NSApp.activate(ignoringOtherApps: true)
        editorSuspended = false
        editor.makeKeyAndOrderFront(nil)
    }
    private func foregroundChanged(_ activated: CaptureForegroundIdentity?) {
        guard session.phase == .capturing else { return }
        if CaptureInvocationGate.invalidated(expected: initialForeground, activated: activated) {
            fail(L10n.text("Ön plandaki uygulama değişti. Yeniden dene."))
        }
    }
    private func spaceChanged() { fail(L10n.text("Masaüstü değişti. Yeniden dene.")) }
    private func sessionDeactivated() { if hasActiveSession { fail(L10n.text("Oturum veya ekran uyku durumuna geçti. Görüntü kapatıldı.")) } }
}
