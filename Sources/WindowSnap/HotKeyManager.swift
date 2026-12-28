import Carbon
import Cocoa
import Combine

@MainActor
public final class HotKeyManager: ObservableObject, @unchecked Sendable {
    public static let shared = HotKeyManager()
    
    struct Definition: Equatable {
        let id: UInt32
        let keyCode: UInt32
        let modifiers: UInt32
        let action: SnapAction
    }

    @Published public private(set) var registrationError: String?
    @Published private(set) var shortcutsActive = false
    private var handlerRef: EventHandlerRef?
    private var isInstalled = false
    private var handlerError: OSStatus?
    private lazy var registration = HotKeyRegistrationController<Definition, EventHotKeyRef>(
        definitions: Self.definitions,
        register: { definition in
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x57494E4D), id: definition.id)
            let status = RegisterEventHotKey(definition.keyCode, definition.modifiers, id, GetEventDispatcherTarget(), Self.registrationOptions, &ref)
            guard status == noErr, let ref else { return .failure(.registration(status == noErr ? -1 : status)) }
            return .success(ref)
        },
        unregister: { UnregisterEventHotKey($0) == noErr }
    )

    // Nonexclusive registrations may succeed but fail to receive a chord
    // already owned by another app. An exclusive request makes failure real.
    static let registrationOptions = UInt32(kEventHotKeyExclusive)

    static let definitions: [Definition] = [
        .init(id: 1, keyCode: UInt32(kVK_LeftArrow), modifiers: UInt32(controlKey | optionKey), action: .leftHalf),
        .init(id: 2, keyCode: UInt32(kVK_RightArrow), modifiers: UInt32(controlKey | optionKey), action: .rightHalf),
        .init(id: 3, keyCode: UInt32(kVK_UpArrow), modifiers: UInt32(controlKey | optionKey), action: .maximize),
        .init(id: 4, keyCode: UInt32(kVK_DownArrow), modifiers: UInt32(controlKey | optionKey), action: .restore)
    ]

    private init() {}

    public func start() {
        guard !isInstalled else { updateEnabled(AppSettings.shared.windowSnapEnabled && AppSettings.shared.snapShortcutsEnabled); return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var installedRef: EventHandlerRef?
        let result = InstallEventHandler(
            GetEventDispatcherTarget(),
            { (_, eventRef, _) -> OSStatus in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(eventRef, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                guard status == noErr, hotKeyID.signature == OSType(0x57494E4D) else { return OSStatus(eventNotHandledErr) }
                HotKeyManager.shared.handleHotKey(id: hotKeyID.id)
                return noErr
            }, 1, &eventType, nil, &installedRef
        )
        guard result == noErr, let installedRef else {
            let error = result == noErr ? -1 : result
            handlerError = error
            registrationError = L10n.format("Kısayol dinleyicisi kurulamadı (%@).", String(describing: error))
            return
        }
        handlerError = nil
        handlerRef = installedRef
        isInstalled = true
        updateEnabled(AppSettings.shared.windowSnapEnabled && AppSettings.shared.snapShortcutsEnabled)
    }

    func stop() {
        shortcutsActive = false
        guard isInstalled else { handlerError = nil; registrationError = nil; return }
        // If releasing a registration fails, retain its ownership and report
        // the error; retry on resume instead of installing duplicate handlers.
        updateEnabled(false)
        guard registrationError == nil, let handlerRef else { return }
        let result = RemoveEventHandler(handlerRef)
        guard result == noErr else {
            registrationError = L10n.format("Kısayol dinleyicisi bırakılamadı (%@).", String(describing: result))
            return
        }
        self.handlerRef = nil
        isInstalled = false
    }

    func retryPendingReleaseIfNeeded() {
        if isInstalled && registrationError != nil { stop() }
    }

    func updateEnabled(_ enabled: Bool) {
        guard isInstalled else {
            shortcutsActive = false
            if let handlerError { registrationError = L10n.format("Kısayol dinleyicisi kurulamadı (%@).", String(describing: handlerError)) }
            return
        }
        switch registration.sync(preferenceEnabled: enabled, accessibilityTrusted: AXIsProcessTrusted()) {
        case .registration(let code): registrationError = L10n.format("Yaslama kısayolu kaydedilemedi (%@); başka bir uygulamayla çakışıyor olabilir.", String(describing: code))
        case .release: registrationError = L10n.text("Bazı yaslama kısayolları bırakılamadı.")
        case nil: registrationError = nil
        }
        shortcutsActive = enabled && registration.isFullyRegistered
    }

    private func handleHotKey(id: UInt32) {
        let defaults = UserDefaults.standard
        let snapEnabled = defaults.object(forKey: "snapShortcutsEnabled") as? Bool ?? true
        guard FeatureRuntime.shared.isActive, FeatureDefaults.windowSnapEnabled(defaults), snapEnabled else { return }
        
        guard registration.isFullyRegistered, AXIsProcessTrusted(),
              let definition = Self.definitions.first(where: { $0.id == id }) else { return }
        SnapEngine.shared.handleShortcutAction(definition.action)
    }
}
