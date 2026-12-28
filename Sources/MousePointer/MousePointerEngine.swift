import Cocoa
import IOKit
import IOKit.hid
import Combine

/// Cursor acceleration & speed control for external mice.
///
/// Approach modelled on LinearMouse (MIT): the pointer resolution / acceleration
/// properties of independently confirmed external mouse services may be overridden.
/// Never touches `com.apple.mouse.scaling`, keeps live-service baselines in
/// memory and rechecks after reconnect/wake. The same settings apply globally;
/// an application activation cannot suspend or reapply mouse properties.
///
/// All of the `IOHIDEventSystemClient*` symbols are private IOKit SPI resolved via
/// `dlsym` at runtime; if they ever disappear the engine degrades to a no-op.
enum MousePointerStatus: Equatable {
    case disabled, noDevice, ambiguous, unavailable, unsupported, monitorUnavailable, applied(Int), error, restoreFailed
    case partial(applied: Int, unsupported: Int, failed: Int, restoreFailed: Int, trackingLimited: Int)
    case limited(applied: Int, trackingLimited: Int)

    var trackingSpeedUnavailable: Bool {
        switch self {
        case let .limited(applied, trackingLimited), let .partial(applied, _, _, _, trackingLimited):
            applied > 0 && applied == trackingLimited
        default: false
        }
    }

    var cursorControlsAvailable: Bool {
        switch self {
        case .applied(let count), .limited(let count, _), .partial(let count, _, _, _, _): return count > 0
        default: return false
        }
    }

    var hasRestoreFailure: Bool {
        switch self {
        case .restoreFailed: return true
        case .partial(_, _, _, let failures, _): return failures > 0
        default: return false
        }
    }

    /// Healthy diagnostics stay out of the panel; specific failures and
    /// partial capability remain distinguishable from a missing device.
    var panelIssue: String? {
        switch self {
        case .applied: return nil
        case .disabled: return L10n.text("Fare denetimi çalışmıyor.")
        case .noDevice: return L10n.text("Harici fare bağlı değil.")
        case .ambiguous: return L10n.text("Harici fare doğrulanamadı.")
        case .unavailable: return L10n.text("Fare bağlantısına erişilemiyor.")
        case .unsupported: return L10n.text("Bu farede imleç ayarları desteklenmiyor.")
        case .monitorUnavailable: return L10n.text("Fare bağlantı takibi başlatılamadı.")
        case .error: return L10n.text("İmleç ayarları uygulanamadı.")
        case .restoreFailed: return nil
        case .limited(let applied, let count):
            if count == 0 { return nil }
            return applied == count ? L10n.text("Doğrusal hız ayarı desteklenmiyor.") : L10n.text("Bazı farelerde hız ayarı desteklenmiyor.")
        case .partial(_, let unsupported, let failed, _, let trackingLimited):
            var issues = [String]()
            if unsupported > 0 { issues.append(L10n.text("Bazı fareler desteklenmiyor.")) }
            if failed > 0 { issues.append(L10n.text("Bazı farelere ayarlar uygulanamadı.")) }
            if trackingLimited > 0 { issues.append(L10n.text("Bazı farelerde hız ayarı yok.")) }
            return issues.isEmpty ? nil : issues.joined(separator: " ")
        }
    }

    var description: String {
        switch self {
        case .disabled: return L10n.text("Kapalı")
        case .noDevice: return L10n.text("Fare bulunamadı")
        case .ambiguous: return L10n.text("Doğrulanmış harici fare yok")
        case .unavailable: return L10n.text("Fare servis listesine erişilemiyor")
        case .unsupported: return L10n.text("Cihaz ayarları okunamıyor veya desteklenmiyor")
        case .monitorUnavailable: return L10n.text("Bağlantı takibi başlatılamadı; fare denetimi uygulanmadı")
        case .applied(let count): return L10n.format("%@ fare: ayarlar geri okunarak doğrulandı.", String(describing: count))
        case .error: return L10n.text("Ayar uygulanamadı; yapılan değişiklikler geri alındı")
        case .restoreFailed: return L10n.text("Geri yükleme doğrulanamadı; cihazı kontrol edin")
        case let .limited(applied, trackingLimited):
            return L10n.format("%@ fare doğrulandı; %@ farede ivme kapalı, hız ayarı desteklenmiyor.", String(describing: applied), String(describing: trackingLimited))
        case let .partial(applied, unsupported, failed, restoreFailed, trackingLimited):
            let detail = L10n.format("%@ fare doğrulandı · %@ desteklenmiyor · %@ hata", String(describing: applied), String(describing: unsupported), String(describing: failed))
            let limitation = trackingLimited > 0 ? L10n.format(" · %@ farede hız ayarı yok", String(describing: trackingLimited)) : ""
            return detail + limitation + (restoreFailed > 0 ? L10n.format(" · Geri yükleme doğrulanamadı: %@", String(describing: restoreFailed)) : "")
        }
    }
}

@MainActor
public final class MousePointerEngine: ObservableObject {
    public static let shared = MousePointerEngine()
    static let hidTopologyDidChange = Notification.Name("WinMacHIDTopologyDidChange")

    private var started = false
    private var ioNotifyPort: IONotificationPortRef?
    private var ioIterator: io_iterator_t = 0
    private var ioTerminationIterator: io_iterator_t = 0
    private var hardwareMonitoringAvailable = false
    private var topologyPending = false
    private var scrollSelectionCache = ScrollSelectionCache()
    var scrollSelection: MouseDeviceSelection { scrollSelectionCache.selection }
    var scrollFeatureEnabled: Bool {
        started && hardwareMonitoringAvailable && !topologyPending &&
            AppSettings.shared.mousePointerEnabled
    }

    @discardableResult
    private func invalidateScrollSelection() -> UInt64 {
        let generation = scrollSelectionCache.invalidate()
        ScrollOutputStatus.shared.setSelection(.unavailable)
        EventTapManager.shared.publishScrollState(force: true)
        return generation
    }
    private let controller = GlobalMouseController()
    private var callbacks = MouseCallbackGeneration()
    @Published private(set) var status: MousePointerStatus = .disabled

    private init() {}

    // MARK: - Lifecycle

    public func start() {
        guard !started else { syncFromSettings(); return }
        started = true
        topologyPending = false

        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.didWakeNotification, object: nil)

        registerHardwareReconnectNotification()
        _ = invalidateScrollSelection()
        syncFromSettings()
    }

    /// Re-reads AppSettings and applies or restores accordingly. Call after any setting change.
    public func syncFromSettings() {
        guard started else { return }
        let settings = AppSettings.shared
        MouseSyncPolicy.sync(enabled: settings.mousePointerEnabled,
                             monitoring: hardwareMonitoringAvailable,
                             deactivate: { self.deactivate(next: $0) },
                             apply: { if !self.topologyPending { self.applyOverrides() } })
    }

    public func stop() {
        guard started || !controller.retainedServiceIDs.isEmpty else { return }
        callbacks.invalidate()
        started = false
        invalidateScrollSelection()
        topologyPending = false
        deactivate(next: .disabled)
        hardwareMonitoringAvailable = false
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if ioIterator != 0 {
            IOObjectRelease(ioIterator)
            ioIterator = 0
        }
        if ioTerminationIterator != 0 {
            IOObjectRelease(ioTerminationIterator)
            ioTerminationIterator = 0
        }
        if let port = ioNotifyPort {
            IONotificationPortDestroy(port)
            ioNotifyPort = nil
        }
        if controller.retainedServiceIDs.isEmpty { clientCache.reset() }
    }

    var canRetryDisabledRestore: Bool { !started && !controller.retainedServiceIDs.isEmpty }

    func retryPendingRestoreIfNeeded() {
        guard !started, !controller.retainedServiceIDs.isEmpty else { return }
        deactivate(next: .disabled)
        if controller.retainedServiceIDs.isEmpty { clientCache.reset() }
    }

    private func deactivate(next: MousePointerStatus) {
        guard !controller.retainedServiceIDs.isEmpty else {
            status = next
            _ = invalidateScrollSelection()
            return
        }
        let inventory = liveMouseInventory()
        let summary = controller.reconcile(inventory: inventory, preferences: nil)
        status = summary.restoreFailed > 0 ? .restoreFailed : next
        updateScrollSelection(inventory)
    }

    private func applyOverrides() {
        let inventory = liveMouseInventory()
        let settings = AppSettings.shared
        let summary = controller.reconcile(inventory: inventory, preferences: GlobalMousePreferences(
            speed: settings.mousePointerNormalizedSpeed, trackingSpeed: settings.mousePointerTrackingSpeed,
            acceleration: settings.mousePointerAcceleration,
            disableAcceleration: settings.mousePointerDisableAccel))
        updateScrollSelection(inventory)
        if summary.applied > 0 {
            if summary.hasProblem {
                status = .partial(applied: summary.applied, unsupported: summary.unsupported, failed: summary.failed,
                                  restoreFailed: summary.restoreFailed, trackingLimited: summary.trackingLimited)
            } else if summary.trackingLimited > 0 {
                status = .limited(applied: summary.applied, trackingLimited: summary.trackingLimited)
            } else { status = .applied(summary.applied) }
        } else if summary.restoreFailed > 0 { status = .restoreFailed }
        else if summary.failed > 0 { status = .error }
        else if summary.unsupported > 0 { status = .unsupported }
        else {
            switch inventory?.selection ?? .unavailable {
            case .none: status = .noDevice
            case .ambiguous: status = .ambiguous
            default: status = .unavailable
            }
        }
    }

    private func updateScrollSelection(_ inventory: LiveMouseInventory?) {
        // An unmonitored or changing topology must remain unavailable.
        guard !topologyPending else { return }
        let ticket = scrollSelectionCache.generation
        if started, hardwareMonitoringAvailable, let inventory {
            scrollSelectionCache.update(inventory.selection, for: ticket)
            ScrollOutputStatus.shared.setSelection(inventory.selection)
            EventTapManager.shared.publishScrollState()
        } else {
            invalidateScrollSelection()
        }
    }

    // MARK: - Notifications

    @objc private func handleWake() {
        guard started else { return }
        topologyPending = true
        let selectionGeneration = invalidateScrollSelection()
        NotificationCenter.default.post(name: Self.hidTopologyDidChange, object: nil)
        let generation = callbacks.current
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.started, self.callbacks.isCurrent(generation) else { return }
            self.reconcileAfterHardwareChange(for: selectionGeneration)
        }
    }

    private func reconcileAfterHardwareChange(for generation: UInt64) {
        guard scrollSelectionCache.canRefresh(for: generation, monitoringAvailable: hardwareMonitoringAvailable) else { return }
        topologyPending = false
        syncFromSettings()
    }

    /// Re-evaluate selection when an HID device is added or removed.
    private func registerHardwareReconnectNotification() {
        let port = IONotificationPortCreate(kIOMainPortDefault)
        guard let port else { return }
        ioNotifyPort = port
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)

        let matching = IOServiceMatching("IOHIDDevice")
        let callback: IOServiceMatchingCallback = { context, iterator in
            // Drain the iterator (required to re-arm the notification) then re-apply.
            while case let next = IOIteratorNext(iterator), next != 0 { IOObjectRelease(next) }
            guard let context else { return }
            let engine = Unmanaged<MousePointerEngine>.fromOpaque(context).takeUnretainedValue()
            // Notification delivery is configured on the main queue. Capture
            // the lifecycle before the actor task can be delayed by stop/start.
            let generations = MainActor.assumeIsolated { () -> (UInt64, UInt64)? in
                guard engine.started else { return nil }
                engine.topologyPending = true
                let selectionGeneration = engine.invalidateScrollSelection()
                NotificationCenter.default.post(name: MousePointerEngine.hidTopologyDidChange, object: nil)
                return (engine.callbacks.current, selectionGeneration)
            }
            guard let (generation, selectionGeneration) = generations else { return }
            Task { @MainActor in
                guard engine.started, engine.callbacks.isCurrent(generation) else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    guard engine.started, engine.callbacks.isCurrent(generation) else { return }
                    engine.reconcileAfterHardwareChange(for: selectionGeneration)
                }
            }
        }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        var iter: io_iterator_t = 0
        let kr = IOServiceAddMatchingNotification(port, kIOMatchedNotification, matching, callback, ctx, &iter)
        if kr == KERN_SUCCESS {
            ioIterator = iter
            while case let next = IOIteratorNext(iter), next != 0 { IOObjectRelease(next) } // arm
        }
        var terminated: io_iterator_t = 0
        let terminationResult = IOServiceAddMatchingNotification(port, kIOTerminatedNotification,
            IOServiceMatching("IOHIDDevice"), callback, ctx, &terminated)
        if terminationResult == KERN_SUCCESS {
            ioTerminationIterator = terminated
            while case let next = IOIteratorNext(terminated), next != 0 { IOObjectRelease(next) }
        }
        hardwareMonitoringAvailable = kr == KERN_SUCCESS && terminationResult == KERN_SUCCESS
    }

    // MARK: - IOHID service enumeration (private SPI via dlsym)

    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias SetMatchingMultipleFn = @convention(c) (AnyObject, CFArray) -> Void
    private typealias CopyPropertyFn = @convention(c) (AnyObject, CFString) -> Unmanaged<CFTypeRef>?
    private typealias SetPropertyFn = @convention(c) (AnyObject, CFString, CFTypeRef) -> DarwinBoolean
    private typealias ConformsToFn = @convention(c) (AnyObject, UInt32, UInt32) -> DarwinBoolean
    private typealias RegistryIDFn = @convention(c) (AnyObject) -> Unmanaged<CFTypeRef>?

    private struct SPI {
        let create: CreateFn
        let copyServices: CopyServicesFn
        let setMatchingMultiple: SetMatchingMultipleFn
        let copyProperty: CopyPropertyFn
        let setProperty: SetPropertyFn?
        let conformsTo: ConformsToFn?
        let registryID: RegistryIDFn?
    }

    private static let spi: SPI? = {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return nil }
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            guard let p = dlsym(h, name) else { return nil }
            return unsafeBitCast(p, to: T.self)
        }
        guard let create = sym("IOHIDEventSystemClientCreate", CreateFn.self),
              let copyServices = sym("IOHIDEventSystemClientCopyServices", CopyServicesFn.self),
              let setMatching = sym("IOHIDEventSystemClientSetMatchingMultiple", SetMatchingMultipleFn.self),
              let copyProperty = sym("IOHIDServiceClientCopyProperty", CopyPropertyFn.self)
        else { return nil }
        return SPI(create: create, copyServices: copyServices, setMatchingMultiple: setMatching, copyProperty: copyProperty,
                   setProperty: sym("IOHIDServiceClientSetProperty", SetPropertyFn.self), conformsTo: sym("IOHIDServiceClientConformsTo", ConformsToFn.self),
                   registryID: sym("IOHIDServiceClientGetRegistryID", RegistryIDFn.self))
    }()

    private var clientCache = MouseServiceClientCache<AnyObject>()

    private func liveMouseInventory() -> LiveMouseInventory? {
        guard let spi = Self.spi, let conforms = spi.conformsTo, let registryID = spi.registryID else { return nil }
        guard let services: [AnyObject] = clientCache.query(
            create: {
                guard let client = spi.create(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
                spi.setMatchingMultiple(client, PointerKitMouseDiscovery.mouseOrPointerMatches)
                return client
            },
            list: { spi.copyServices($0)?.takeRetainedValue() as? [AnyObject] }
        ) else { return nil }

        var candidates: [MouseDeviceCandidate] = []
        var byID: [UInt64: LiveMouseService] = [:]
        var presentIDs = Set<UInt64>()
        for service in services {
            let id = (registryID(service)?.takeUnretainedValue() as? NSNumber)?.uint64Value
            // Missing IDs make detachment inference unsafe, without vetoing
            // other independently identified services.
            guard let id, id != 0 else {
                presentIDs.formUnion(controller.retainedServiceIDs)
                candidates.append(MouseDeviceCandidate(registryID: nil, transport: nil,
                    conformsToMouse: false, conformsToTouchpad: false, isBuiltIn: false,
                    primaryUsagePage: nil, primaryUsage: nil))
                continue
            }
            presentIDs.insert(id)
            let device = PointerKitMouseDiscovery.device(for: id)
            func property<T>(_ key: String) -> T? {
                PointerKitMouseDiscovery.staticProperty(key, device: device) { Self.copyProperty(service, $0) }
            }
            let touchpad = conforms(service, UInt32(kHIDPage_Digitizer), UInt32(kHIDUsage_Dig_TouchPad)).boolValue
                || (device.map { IOHIDDeviceConformsTo($0, UInt32(kHIDPage_Digitizer), UInt32(kHIDUsage_Dig_TouchPad)) } ?? false)
            let mouse = conforms(service, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Mouse)).boolValue
            let primaryPage = Self.copyProperty(service, "PrimaryUsagePage") as? Int ?? property("PrimaryUsagePage")
            let primaryUsage = Self.copyProperty(service, "PrimaryUsage") as? Int ?? property("PrimaryUsage")
            let builtIn: Bool = property("Built-In") ?? false
            let transport: String? = property(kIOHIDTransportKey)
            candidates.append(MouseDeviceCandidate(registryID: id, transport: transport,
                conformsToMouse: mouse && device != nil, conformsToTouchpad: touchpad, isBuiltIn: builtIn,
                primaryUsagePage: primaryPage, primaryUsage: primaryUsage))
            byID[id] = LiveMouseService(id: id, identity: service,
                accelerationType: Self.copyProperty(service, "HIDPointerAccelerationType") as? String,
                io: ServiceIO(id: id, service: service))
        }
        let selection = MouseDeviceSelection.choose(candidates)
        // A filtered discovery list can omit a still-live service that no
        // longer matches. Retain its pending restore as long as the registry
        // entry exists, but never write it unless reclassified.
        for id in controller.retainedServiceIDs.subtracting(presentIDs) {
            if let matching = IORegistryEntryIDMatching(id) {
                let entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
                if entry != 0 { presentIDs.insert(id); IOObjectRelease(entry) }
            }
        }
        return LiveMouseInventory(selection: selection, presentIDs: presentIDs,
                                  services: byID.filter { selection.contains($0.key) })
    }

    // MARK: - Typed property helpers
    fileprivate static func copyProperty(_ service: AnyObject, _ key: String) -> Any? {
        guard let spi = spi else { return nil }
        return spi.copyProperty(service, key as CFString)?.takeRetainedValue()
    }

    @MainActor
    private final class ServiceIO: MousePropertyIO {
        private let id: UInt64
        private let service: AnyObject
        init(id: UInt64, service: AnyObject) { self.id = id; self.service = service }
        var available: Bool { MousePointerEngine.spi?.setProperty != nil }
        private func propertyKey(_ key: MouseProperty) -> String {
            switch key {
            case .resolution: return kIOHIDPointerResolutionKey
            case .linear: return "HIDUseLinearScalingMouseAcceleration"
            case .mouseAcceleration: return "HIDMouseAcceleration"
            case .pointerAcceleration: return "HIDPointerAcceleration"
            }
        }
        func read(_ serviceID: UInt64, _ key: MouseProperty) -> NSNumber? {
            guard serviceID == id else { return nil }
            return MousePointerEngine.copyProperty(service, propertyKey(key)) as? NSNumber
        }
        func write(_ serviceID: UInt64, _ key: MouseProperty, _ value: NSNumber) -> Bool {
            guard serviceID == id, let setter = MousePointerEngine.spi?.setProperty,
                  let matching = IORegistryEntryIDMatching(id) else { return false }
            let live = IOServiceGetMatchingService(kIOMainPortDefault, matching)
            guard live != 0 else { return false }
            defer { IOObjectRelease(live) }
            return setter(service, propertyKey(key) as CFString, value).boolValue
        }
    }

}
