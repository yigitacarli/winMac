import CoreGraphics
import Foundation
import Cocoa
import ApplicationServices
import Carbon

public final class EventTapManager: @unchecked Sendable {
    public static let shared = EventTapManager()
    
    private var globalEventTap: CFMachPort?
    private var eventRunLoopSource: CFRunLoopSource?
    private let lifecycle = EventTapLifecycleGate()
    @MainActor private var snapActivationObserver: NSObjectProtocol?
    @MainActor private var keyboardLayoutObserver: NSObjectProtocol?
    @MainActor private lazy var snapContext = SnapContextGate()
    @MainActor private var scrollActivationObserver: NSObjectProtocol?

    private let scrollSnapshot = ScrollThreadSnapshot()
    @MainActor private lazy var scrollThread = ScrollEventThread(
        snapshot: scrollSnapshot,
        status: { [weak self] active, revision in DispatchQueue.main.async {
            guard self?.scrollSnapshot.read().revision == revision else { return }
            ScrollOutputStatus.shared.setTapActive(active)
        } },
        failure: { [weak self] failed, revision in DispatchQueue.main.async {
            guard self?.scrollSnapshot.read().revision == revision else { return }
            if failed { ScrollOutputStatus.shared.markFailed() }
            else { ScrollOutputStatus.shared.reset() }
        } },
        routeLimited: { [weak self] limited, revision in DispatchQueue.main.async {
            guard self?.scrollSnapshot.read().revision == revision else { return }
            ScrollOutputStatus.shared.setRouteLimited(limited)
        } }
    )

    private init() {}

    @MainActor func invalidateSnapContext() { snapContext.invalidate() }

    @MainActor func cancelScrollMotion() { publishScrollState(force: true) }

    @MainActor func publishScrollState(force: Bool = false) {
        let mouse = MousePointerEngine.shared
        let enabled = mouse.scrollFeatureEnabled && FeatureRuntime.shared.isActive &&
            ScrollHIDSender.isAvailable && ScrollHIDServiceResolver.isAvailable && AXIsProcessTrusted()
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let preferences = AppSettings.shared.scrollPreferences
        let previousRevision = scrollThread.snapshot.read().revision
        scrollThread.snapshot.publish(selection: mouse.scrollSelection,
            application: pid.flatMap { $0 > 0 ? "pid:\($0)" : nil },
            configuration: .init(enabled: enabled, speed: preferences.speed,
                                 inverted: preferences.inverted, duration: preferences.duration),
            force: force)
        if enabled {
            if previousRevision != scrollThread.snapshot.read().revision { ScrollOutputStatus.shared.reset() }
            ScrollOutputStatus.shared.setTapActive(scrollThread.start())
            if scrollActivationObserver == nil {
                scrollActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.publishScrollState(force: true) }
                }
            }
        } else {
            scrollThread.stop()
            ScrollOutputStatus.shared.setTapActive(false)
            if let observer = scrollActivationObserver {
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
                scrollActivationObserver = nil
            }
        }
    }

    public func start() {
        let ticket = lifecycle.requestRunning(true)
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.startOnMain(ticket) }
            return
        }
        startOnMain(ticket)
    }

    private func startOnMain(_ ticket: EventTapLifecycleGate.Ticket) {
        guard lifecycle.isCurrent(ticket) else { return }
        // CGEventTap requires Accessibility permissions
        if AXIsProcessTrusted() {
            startUnifiedEventTap()
        } else {
            print("[WinMac] Accessibility permission not yet granted; shortcuts and EventTap deferred.")
        }
    }
    
    public func stop() {
        let ticket = lifecycle.requestRunning(false)
        CtrlToCmdMapper.shared.reset()
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.stopOnMain(ticket) }
            return
        }
        stopOnMain(ticket)
    }

    private func stopOnMain(_ ticket: EventTapLifecycleGate.Ticket) {
        guard lifecycle.isCurrent(ticket) else { return }
        stopUnifiedEventTap()
        MainActor.assumeIsolated {
            SnapEngine.shared.cancelPendingDrag()
        }
        print("[WinMac] Unified event tap stopped.")
    }
    
    // MARK: - Unified Global Event Tap (Scroll, Key, Drag, Snap)
    static let observedEventMask: CGEventMask = (
        (1 << CGEventType.keyDown.rawValue) |
        (1 << CGEventType.keyUp.rawValue) |
        (1 << CGEventType.leftMouseDown.rawValue) |
        (1 << CGEventType.leftMouseDragged.rawValue) |
        (1 << CGEventType.leftMouseUp.rawValue)
    )

    private func startUnifiedEventTap() {
        guard globalEventTap == nil else { return }
        
        let callback: CGEventTapCallBack = { (_, type, event, refcon) -> Unmanaged<CGEvent>? in
            guard let refcon = refcon else {
                return Unmanaged.passUnretained(event)
            }
            let manager = Unmanaged<EventTapManager>.fromOpaque(refcon).takeUnretainedValue()
            return manager.handleSystemEvent(type: type, event: event)
        }
        
        var tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: Self.observedEventMask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        
        if tap == nil {
            tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: Self.observedEventMask,
                callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        }
        
        guard let validTap = tap else {
            MainActor.assumeIsolated { ScrollOutputStatus.shared.setMainInputTapActive(false) }
            print("[WinMac] Warning: Failed to create Unified EventTap.")
            return
        }
        
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, validTap, 0) else {
            CGEvent.tapEnable(tap: validTap, enable: false)
            CFMachPortInvalidate(validTap)
            MainActor.assumeIsolated { ScrollOutputStatus.shared.setMainInputTapActive(false) }
            return
        }
        CtrlToCmdMapper.shared.reset()
        self.globalEventTap = validTap
        self.eventRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        MainActor.assumeIsolated {
            if keyboardLayoutObserver == nil {
                keyboardLayoutObserver = DistributedNotificationCenter.default().addObserver(
                    forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                    object: nil, queue: .main
                ) { _ in
                    MainActor.assumeIsolated {
                        KeyboardLayoutResolver.shared.invalidate()
                        CtrlToCmdMapper.shared.reset()
                        if FeatureRuntime.shared.waitingForKeyboardDrain { FeatureRuntime.shared.refreshPreferences() }
                    }
                }
            }
            snapContext.start(displayCenter: .default, workspaceCenter: NSWorkspace.shared.notificationCenter) {
                SnapEngine.shared.cancelPendingDrag()
            }
            if snapActivationObserver == nil {
                snapActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
                ) { notification in
                    let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                    CtrlToCmdMapper.shared.reset()
                    MainActor.assumeIsolated {
                        SnapEngine.shared.applicationDidChange(to: pid)
                        if FeatureRuntime.shared.waitingForKeyboardDrain { FeatureRuntime.shared.refreshPreferences() }
                    }
                }
            }
        }
        CGEvent.tapEnable(tap: validTap, enable: true)
        MainActor.assumeIsolated { ScrollOutputStatus.shared.setMainInputTapActive(CGEvent.tapIsEnabled(tap: validTap)) }
        print("[WinMac] Unified System EventTap successfully running.")
    }
    
    private func stopUnifiedEventTap() {
        CtrlToCmdMapper.shared.reset()
        MainActor.assumeIsolated {
            ScrollOutputStatus.shared.setMainInputTapActive(false)
            if let observer = snapActivationObserver {
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
                snapActivationObserver = nil
            }
            if let observer = keyboardLayoutObserver {
                DistributedNotificationCenter.default().removeObserver(observer)
                keyboardLayoutObserver = nil
            }
            KeyboardLayoutResolver.shared.invalidate()
            snapContext.stop()
        }
        if let tap = globalEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = eventRunLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
                CFRunLoopSourceInvalidate(source)
                eventRunLoopSource = nil
            }
            // Disabling the callback is not sufficient: WindowServer can
            // retain the Mach-port registration until it is invalidated.
            CFMachPortInvalidate(tap)
            globalEventTap = nil
        }
    }
    
    // MARK: - Event Handler Pipeline
    private func handleSystemEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // Re-enable tap if disabled by system timeout
        if type == .tapDisabledByUserInput || type == .tapDisabledByTimeout {
            CtrlToCmdMapper.shared.reset()
            MainActor.assumeIsolated { invalidateSnapContext() }
            DispatchQueue.main.async {
                if FeatureRuntime.shared.waitingForKeyboardDrain { FeatureRuntime.shared.refreshPreferences() }
            }
            if let tap = globalEventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
                MainActor.assumeIsolated { ScrollOutputStatus.shared.setMainInputTapActive(CGEvent.tapIsEnabled(tap: tap)) }
            }
            return Unmanaged.passUnretained(event)
        }

        // Capture the current running generation so queued drag events cannot
        // affect a later resumed session.
        if type == .leftMouseDown || type == .leftMouseDragged || type == .leftMouseUp {
            MainActor.assumeIsolated { SnapRouteDiagnostics.received(type) }
        }
        guard let ticket = lifecycle.runningTicket() else {
            MainActor.assumeIsolated { SnapRouteDiagnostics.mark(.staleTicket) }
            return Unmanaged.passUnretained(event)
        }
        // Capture the coordinate of the actual event, not a later read of
        // the live pointer. Convert the Quartz coordinate once on the main tap.
        if type == .leftMouseDown || type == .leftMouseDragged || type == .leftMouseUp {
            let quartz = event.location
            let rawNumber = type == .leftMouseDown ? event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent) : 0
            let number = rawNumber > 0 ? CGWindowID(exactly: rawNumber) : nil
            guard let primaryMaxY = MainActor.assumeIsolated({ NSScreen.screens.first?.frame.maxY }) else {
                MainActor.assumeIsolated { SnapRouteDiagnostics.mark(.noScreen) }
                return Unmanaged.passUnretained(event)
            }
            let point = Self.snapPoint(fromQuartz: quartz, primaryMaxY: primaryMaxY)
            let contextGeneration = MainActor.assumeIsolated { snapContext.generation }
            let eventTarget = type == .leftMouseDown ? event.getIntegerValueField(.eventTargetUnixProcessID) : 0
            let pinnedSeed: SnapDragSeed? = MainActor.assumeIsolated {
                guard type == .leftMouseDown, FeatureRuntime.shared.isActive,
                      FeatureDefaults.windowSnapEnabled(.standard),
                      (UserDefaults.standard.object(forKey: "dragToSnapEnabled") as? Bool ?? true) else { return nil }
                return SnapWindowAccess.clickSeed(at: point, eventNumber: number, eventTarget: eventTarget)
            }
            DispatchQueue.main.async {
                guard self.lifecycle.isCurrent(ticket) else { SnapRouteDiagnostics.mark(.staleTicket); return }
                guard self.snapContext.isCurrent(contextGeneration) else { SnapRouteDiagnostics.mark(.staleContext); return }
                SnapRouteDiagnostics.routed(type)
                switch type {
                case .leftMouseDown: SnapEngine.shared.handleMouseDown(point: point, eventNumber: number, pinnedSeed: pinnedSeed, requiresPinnedSeed: true)
                case .leftMouseDragged: SnapEngine.shared.handleMouseDrag(point: point)
                case .leftMouseUp: SnapEngine.shared.handleMouseUp(point: point)
                default: break
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown || type == .keyUp else { return Unmanaged.passUnretained(event) }
        if type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 53 {
            DispatchQueue.main.async {
                guard self.lifecycle.isCurrent(ticket) else { return }
                self.invalidateSnapContext()
            }
        }
        // Carbon sees HID events after this tap. The active owned capture chord
        // must arrive unchanged, and the local recorder must see the original
        // physical keys. Do not introduce another tap or global observation.
        let capturePriority = MainActor.assumeIsolated {
            let manager = CaptureHotKeyManager.shared
            let localRecorder = manager.isRecording &&
                NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier &&
                NSApp.keyWindow?.firstResponder is CaptureShortcutRecorder.RecorderView
            return (manager.activeChord, localRecorder)
        }
        if let chord = capturePriority.0, !IsSecureEventInputEnabled(), CtrlToCmdMapper.shared.passToNativeCapture(event,chord:chord) {
            return Unmanaged.passUnretained(event)
        }
        if capturePriority.1 && !CtrlToCmdMapper.shared.hasMappedPress(event) {
            return Unmanaged.passUnretained(event)
        }
        // Drag-only mode and ordinary typing don't inspect layouts or
        // targets. A held mapping still needs focus/layout/secure checks.
        guard KeyboardRemapPolicy.needsLayoutLookup(enabled: FeatureDefaults.keyboardEnabled(.standard),
            hasHeld: CtrlToCmdMapper.shared.hasPendingRelease, type: type, flags: event.flags,
            repeatEvent: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
            marker: event.getIntegerValueField(.eventSourceUserData)) else {
            return Unmanaged.passUnretained(event)
        }
        let rawType = event.getIntegerValueField(.keyboardEventKeyboardType)
        let secureInput = IsSecureEventInputEnabled()
        let layout = secureInput ? nil : MainActor.assumeIsolated {
            KeyboardLayoutResolver.shared.snapshot(rawType: rawType)
        }
        var initialTarget: KeyboardTarget?
        var initialFocus: KeyboardFocusEvidence?
        var suppressMappedRepeat = false
        let routed = Self.routeKeyEvent(event, defaults: .standard,
            target: {
                initialTarget = MainActor.assumeIsolated { Self.keyboardTarget() }
                return initialTarget
            }(), trusted: lifecycle.isCurrent(ticket) && AXIsProcessTrusted(),
            layout: layout, secureInput: secureInput, mapper: .shared,
            focusLookup: { target in
                let evidence = MainActor.assumeIsolated { KeyboardFocusResolver.snapshot(target) }
                initialFocus = evidence
                return evidence
            }, suppressRepeat: { suppressMappedRepeat = true },
            stillCurrent: {
                guard self.lifecycle.isCurrent(ticket), AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return false }
                return MainActor.assumeIsolated {
                    Self.revalidateKeyboardContext(expectedTarget:initialTarget, expectedLayout:layout,
                        expectedFocus:initialFocus, currentTarget:{ Self.keyboardTarget() },
                        currentLayout:{ KeyboardLayoutResolver.shared.snapshot(rawType:rawType) },
                        currentFocus:{ KeyboardFocusResolver.snapshot($0) },
                        canDeliver:{ self.lifecycle.isCurrent(ticket) && AXIsProcessTrusted() && !IsSecureEventInputEnabled() })
                }
            })
        if MainActor.assumeIsolated({ FeatureRuntime.shared.waitingForKeyboardDrain }),
           !CtrlToCmdMapper.shared.hasPendingRelease {
            // Let this event finish delivery before removing the last tap.
            DispatchQueue.main.async {
                FeatureRuntime.shared.refreshPreferences()
            }
        }
        if suppressMappedRepeat, lifecycle.isCurrent(ticket), AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
           MainActor.assumeIsolated({ Self.keyboardTarget() == initialTarget }) {
            return nil
        }
        return Unmanaged.passUnretained(routed)
    }

    /// Remote AX checks can pump the run loop; all delivery gates are
    /// validated again AFTER the second focus query, including input layout.
    static func revalidateKeyboardContext(expectedTarget:KeyboardTarget?, expectedLayout:KeyboardLayoutSnapshot?,
        expectedFocus:KeyboardFocusEvidence?, currentTarget:()->KeyboardTarget?,
        currentLayout:()->KeyboardLayoutSnapshot?, currentFocus:(KeyboardTarget)->KeyboardFocusEvidence,
        canDeliver:()->Bool)->Bool {
        guard let expectedTarget, let expectedLayout, canDeliver(),
              currentTarget()==expectedTarget, currentLayout()==expectedLayout else { return false }
        if let expectedFocus {
            guard currentFocus(expectedTarget)==expectedFocus else { return false }
            return canDeliver() && currentTarget()==expectedTarget && currentLayout()==expectedLayout
        }
        return true
    }

    @MainActor private static func keyboardTarget() -> KeyboardTarget? {
        guard let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated, !app.isHidden else { return nil }
        return KeyboardTarget.make(pid: app.processIdentifier, launchDate: app.launchDate, bundleID: app.bundleIdentifier)
    }

    static func snapPoint(fromQuartz point: CGPoint, primaryMaxY: CGFloat) -> CGPoint {
        WindowCalculation.flipped(point, primaryMaxY: primaryMaxY)
    }

    /// The same non-posting route is used by the event tap and synthetic tests.
    static func routeKeyEvent(
        _ event: CGEvent, defaults: UserDefaults,
        target: @autoclosure () -> KeyboardTarget?, trusted: Bool,
        layout: KeyboardLayoutSnapshot?, secureInput: Bool = false, mapper: CtrlToCmdMapper,
        focusLookup: (KeyboardTarget) -> KeyboardFocusEvidence = { _ in .unknown },
        suppressRepeat: () -> Void = {},
        stillCurrent: () -> Bool = { true }
    ) -> CGEvent {
        let originalFlags = event.flags
        let originalCode = event.getIntegerValueField(.keyboardEventKeycode)
        let originalMarker = event.getIntegerValueField(.eventSourceUserData)
        let originalExclusions = defaults.stringArray(forKey: "excludedAppsForCtrl") ?? KeyboardRemapPolicy.defaultTerminalIDs
        let routed = mapper.handleKeyEvent(event, defaults: defaults, target: target(), trusted: trusted,
                                           layout: layout, secureInput: secureInput, focusLookup: focusLookup, suppressRepeat: suppressRepeat)
        // Recheck mutable OS context before releasing a transformed event.
        // Restore every changed field if recipient/layout/trust changed.
        if routed.flags != originalFlags || routed.getIntegerValueField(.keyboardEventKeycode) != originalCode {
            let contextCurrent = stillCurrent()
            let currentExclusions = defaults.stringArray(forKey: "excludedAppsForCtrl") ?? KeyboardRemapPolicy.defaultTerminalIDs
            if !contextCurrent || (routed.type == .keyDown && !FeatureDefaults.keyboardEnabled(defaults)) ||
                currentExclusions != originalExclusions {
                routed.flags = originalFlags
                routed.setIntegerValueField(.keyboardEventKeycode, value: originalCode)
                mapper.reset()
            } else if originalMarker == 0 {
                // Quartz silently ignores resetting a nonzero userData to
                // zero. Tag only AFTER all rollback gates have passed.
                routed.setIntegerValueField(.eventSourceUserData, value: CtrlToCmdMapper.convertedEventMarker)
            }
        }
        return routed
    }
}
