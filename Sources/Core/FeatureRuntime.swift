import Combine
import Foundation

enum FeatureService: CaseIterable, Hashable {
    case eventTap, snapHotKeys, mouse, autoQuit
}

/// Desired feature state. Main input tap is needed by drag snapping and keyboard remapping.
/// The mouse service owns its independent dedicated scroll tap.
struct FeatureServicePlan: Equatable {
    var mouse = false
    var snapDrag = false
    var snapShortcuts = false
    var autoQuit = false
    var keyboard = false

    var services: Set<FeatureService> {
        var result = Set<FeatureService>()
        if snapDrag || keyboard { result.insert(.eventTap) }
        if snapShortcuts { result.insert(.snapHotKeys) }
        if mouse { result.insert(.mouse) }
        if autoQuit { result.insert(.autoQuit) }
        return result
    }

    @MainActor init(settings: AppSettings) {
        mouse = settings.mousePointerEnabled
        snapDrag = settings.windowSnapEnabled && settings.dragToSnapEnabled
        snapShortcuts = settings.windowSnapEnabled && settings.snapShortcutsEnabled
        autoQuit = settings.swiftQuitEnabled
        keyboard = settings.ctrlToCmdRemapEnabled
    }

    init(mouse: Bool = false, snapDrag: Bool = false, snapShortcuts: Bool = false,
         autoQuit: Bool = false, keyboard: Bool = false) {
        self.mouse = mouse
        self.snapDrag = snapDrag
        self.snapShortcuts = snapShortcuts
        self.autoQuit = autoQuit
        self.keyboard = keyboard
    }
}

/// Single owner of independent requested services. No feature preference or
/// permission is written here. Actual support/error status remains in each
/// service; requested listeners are not proof that an OS registration succeeded.
@MainActor
final class FeatureRuntime: ObservableObject {
    static let shared = FeatureRuntime(
        preferences: { FeatureServicePlan(settings: AppSettings.shared) },
        change: { service, enabled in
            switch (service, enabled) {
            case (.eventTap, true): EventTapManager.shared.start()
            case (.eventTap, false): EventTapManager.shared.stop()
            case (.snapHotKeys, true): HotKeyManager.shared.start()
            case (.snapHotKeys, false): HotKeyManager.shared.stop()
            case (.mouse, true): MousePointerEngine.shared.start()
            case (.mouse, false): MousePointerEngine.shared.stop()
            case (.autoQuit, true): SwiftQuitEngine.shared.start()
            case (.autoQuit, false): SwiftQuitEngine.shared.stop()
            }
        },
        prepareDrag: { SnapWindowAccess.prepareClickSeedLookup() },
        cancelDrag: { EventTapManager.shared.invalidateSnapContext() },
        cancelScroll: { EventTapManager.shared.cancelScrollMotion() },
        pendingKeyboardRelease: { CtrlToCmdMapper.shared.hasPendingRelease },
        resetKeyboard: { CtrlToCmdMapper.shared.reset() },
        retryPendingMouseRestore: { MousePointerEngine.shared.retryPendingRestoreIfNeeded() },
        retryPendingHotKeyRelease: { HotKeyManager.shared.retryPendingReleaseIfNeeded() },
        cancelCapture: { ScreenCaptureController.shared.cancel() }
    )

    @Published private(set) var isPaused = false
    @Published private(set) var isTrusted = false
    private(set) var isActive = false
    private(set) var requestedServices = Set<FeatureService>()
    private var previousPlan = FeatureServicePlan()
    private var terminated = false
    private var drainGeneration: UInt64 = 0
    private var cancelDrain: (() -> Void)?
    var waitingForKeyboardDrain: Bool { cancelDrain != nil }

    private let preferences: () -> FeatureServicePlan
    private let change: (FeatureService, Bool) -> Void
    private let prepareDrag: () -> Void
    private let cancelDrag: () -> Void
    private let cancelScroll: () -> Void
    private let pendingKeyboardRelease: () -> Bool
    private let resetKeyboard: () -> Void
    private let retryPendingMouseRestore: () -> Void
    private let retryPendingHotKeyRelease: () -> Void
    private let cancelCapture: () -> Void
    private let scheduleDrain: (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> (() -> Void)

    init(preferences: @escaping () -> FeatureServicePlan,
         change: @escaping (FeatureService, Bool) -> Void,
         prepareDrag: @escaping () -> Void = {},
         cancelDrag: @escaping () -> Void = {},
         cancelScroll: @escaping () -> Void = {},
         pendingKeyboardRelease: @escaping () -> Bool = { false },
         resetKeyboard: @escaping () -> Void = {},
         retryPendingMouseRestore: @escaping () -> Void = {},
         retryPendingHotKeyRelease: @escaping () -> Void = {},
         cancelCapture: @escaping () -> Void = {},
         scheduleDrain: @escaping (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> (() -> Void) = { delay, action in
            let work = DispatchWorkItem { Task { @MainActor in action() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return { work.cancel() }
         }) {
        self.preferences = preferences
        self.change = change
        self.prepareDrag = prepareDrag
        self.cancelDrag = cancelDrag
        self.cancelScroll = cancelScroll
        self.pendingKeyboardRelease = pendingKeyboardRelease
        self.resetKeyboard = resetKeyboard
        self.retryPendingMouseRestore = retryPendingMouseRestore
        self.retryPendingHotKeyRelease = retryPendingHotKeyRelease
        self.cancelCapture = cancelCapture
        self.scheduleDrain = scheduleDrain
    }

    func setTrusted(_ value: Bool) {
        isTrusted = value
        reconcile()
    }

    func setPaused(_ value: Bool) {
        guard isPaused != value else { return }
        isPaused = value
        if value { cancelCapture() }
        reconcile()
    }

    func shutdown() {
        guard !terminated else { return }
        let wasActive = isActive
        let wasMouseRequested = requestedServices.contains(.mouse)
        let wasHotKeysRequested = requestedServices.contains(.snapHotKeys)
        terminated = true
        cancelCapture()
        reconcile()
        // A failed prior restore remains owned by the live service. One
        // last best-effort retry is possible without restarting monitoring.
        if !wasActive && !wasMouseRequested { retryPendingMouseRestore() }
        if !wasActive && !wasHotKeysRequested { retryPendingHotKeyRelease() }
    }

    func refreshPreferences() { reconcile() }

    private func reconcile() {
        let wasActive = isActive
        let before = requestedServices
        isActive = isTrusted && !isPaused && !terminated
        let next = isActive ? preferences() : FeatureServicePlan()
        if !previousPlan.snapDrag && next.snapDrag { prepareDrag() }
        if previousPlan.snapDrag && !next.snapDrag { cancelDrag() }
        if previousPlan.mouse && !next.mouse { cancelScroll() }
        previousPlan = next

        var desired = next.services
        let drainOnly = isActive && !desired.contains(.eventTap) &&
            requestedServices.contains(.eventTap) && pendingKeyboardRelease()
        if drainOnly {
            desired.insert(.eventTap)
            if !waitingForKeyboardDrain {
                drainGeneration &+= 1
                let generation = drainGeneration
                cancelDrain = scheduleDrain(3) { [weak self] in self?.expireDrain(generation) }
            }
        } else {
            clearDrain()
        }

        // Stop the shared event path before restoring hardware if both
        // are stopping. Hotkeys and auto-quit are independent listeners.
        for service in FeatureService.allCases where requestedServices.contains(service) && !desired.contains(service) {
            requestedServices.remove(service)
            change(service, false)
        }
        if wasActive && !isActive {
            if !before.contains(.mouse) { retryPendingMouseRestore() }
            if !before.contains(.snapHotKeys) { retryPendingHotKeyRelease() }
        }
        for service in FeatureService.allCases where desired.contains(service) && !requestedServices.contains(service) {
            requestedServices.insert(service)
            change(service, true)
        }
    }

    private func clearDrain() {
        if let cancelDrain {
            drainGeneration &+= 1
            cancelDrain()
            self.cancelDrain = nil
        }
    }

    private func expireDrain(_ generation: UInt64) {
        guard waitingForKeyboardDrain, drainGeneration == generation else { return }
        cancelDrain = nil
        resetKeyboard()
        reconcile()
    }
}
