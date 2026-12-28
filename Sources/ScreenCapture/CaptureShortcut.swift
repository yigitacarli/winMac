import AppKit
import Carbon
import Combine

/// Carbon physical chord, recorded only by the focused local recorder.
/// No global key monitoring, no default shortcut, no implicit preference write.
struct CaptureShortcut: Codable, Equatable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32
    let keyLabel: String
    // The preference stores only native identity; labels are presentation and
    // follow the current public keyboard layout on reload. Decode old label
    // fields without rewriting existing values merely by launching the app.
    private enum CodingKeys: String, CodingKey { case keyCode, modifiers, keyLabel }
    init(keyCode:UInt32, modifiers:UInt32, keyLabel:String) {
        self.keyCode=keyCode; self.modifiers=modifiers; self.keyLabel=keyLabel
    }
    init(from decoder: Decoder) throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        keyCode=try c.decode(UInt32.self,forKey:.keyCode)
        modifiers=try c.decode(UInt32.self,forKey:.modifiers)
        keyLabel=(try? c.decode(String.self,forKey:.keyLabel)) ?? L10n.format("Tuş %@", String(describing: keyCode))
    }
    func encode(to encoder: Encoder) throws {
        var c=encoder.container(keyedBy:CodingKeys.self)
        try c.encode(keyCode,forKey:.keyCode)
        try c.encode(modifiers,forKey:.modifiers)
    }
    static func == (lhs:Self,rhs:Self) -> Bool {
        lhs.keyCode == rhs.keyCode && lhs.modifiers == rhs.modifiers
    }
    static let preferenceKey = "screenCaptureShortcutV1"
    static let signature: OSType = 0x574D5343 // WMSC, separate from snap WINM
    private static let mask = UInt32(cmdKey | shiftKey | optionKey | controlKey)
    private static let functions: [UInt32: String] = [122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",109:"F10",103:"F11",111:"F12",105:"F13",107:"F14",113:"F15",106:"F16",64:"F17",79:"F18",80:"F19",90:"F20"]

    var title: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + keyLabel
    }
    var spokenTitle: String {
        var result: [String] = []
        if modifiers & UInt32(controlKey) != 0 { result.append("Control") }
        if modifiers & UInt32(optionKey) != 0 { result.append("Option") }
        if modifiers & UInt32(shiftKey) != 0 { result.append("Shift") }
        if modifiers & UInt32(cmdKey) != 0 { result.append("Command") }
        result.append(keyLabel)
        return result.joined(separator: L10n.text(" artı "))
    }

    enum ValidationIssue: Equatable {
        case unsupported
        var message: String { L10n.text("Bu tuş fiziksel bir klavye tuşu olarak kaydedilemedi.") }
    }

    // Carbon accepts the native virtual key code and four conventional
    // modifiers. No feature-specific whitelist or assumed OS/app conflicts.
    var validationIssue: ValidationIssue? {
        guard keyCode <= UInt32(UInt16.max), modifiers & ~Self.mask == 0 else { return .unsupported }
        return nil
    }
    var isValid: Bool { validationIssue == nil }
    var needsBareConfirmation: Bool { modifiers == 0 }

    static func carbonModifiers(_ flags: CGEventFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.maskCommand) { result |= UInt32(cmdKey) }
        if flags.contains(.maskShift) { result |= UInt32(shiftKey) }
        if flags.contains(.maskAlternate) { result |= UInt32(optionKey) }
        if flags.contains(.maskControl) { result |= UInt32(controlKey) }
        return result
    }

    func matches(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.keyboardEventKeycode) == Int64(keyCode) &&
            Self.carbonModifiers(event.flags) == modifiers
    }

    private static let specialNames: [UInt32:String] = [
        36:"Return",48:"Tab",49:"Space",51:"Delete",53:"Esc",76:"Enter",
        114:"Help",115:"Home",116:"Page Up",117:"Forward Delete",119:"End",121:"Page Down",
        123:"←",124:"→",125:"↓",126:"↑"
    ]
    private static func visibleLabel(_ text:String?) -> String? {
        guard let text, text.count == 1,
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) ||
                  (0xE000...0xF8FF).contains($0.value) || (0xFFF9...0xFFFF).contains($0.value) }) else { return nil }
        let upper = text.uppercased()
        return upper.count == 1 ? upper : text
    }
    @MainActor static func candidate(_ event: NSEvent, secureInput: Bool = IsSecureEventInputEnabled()) -> CaptureShortcut? {
        guard event.type == .keyDown, !event.isARepeat, !secureInput else { return nil }
        let f = event.modifierFlags
        var modifiers: UInt32 = 0
        if f.contains(.command) { modifiers |= UInt32(cmdKey) }
        if f.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if f.contains(.option) { modifiers |= UInt32(optionKey) }
        if f.contains(.control) { modifiers |= UInt32(controlKey) }
        let code = UInt32(event.keyCode)
        // Label only the deliberate local key assignment. Remove Control,
        // Command and Option text transformations; keep Shift for punctuation.
        // Fallback remains a physical key code, never reject a layout/IME.
        let label = Self.functions[code] ?? Self.specialNames[code]
            ?? visibleLabel(event.characters(byApplyingModifiers: f.intersection(.shift)))
            ?? visibleLabel(event.charactersIgnoringModifiers)
            ?? L10n.format("Tuş %@", String(describing: code))
        return Self(keyCode:code,modifiers:modifiers,keyLabel:label)
    }

    @MainActor static func recorded(_ event: NSEvent, secureInput: Bool = IsSecureEventInputEnabled()) -> CaptureShortcut? {
        guard let result = candidate(event, secureInput:secureInput), result.isValid else { return nil }
        return result
    }

    @MainActor static func layoutLabel(keyCode:UInt32, modifiers:UInt32,
                                      source:TISInputSource? = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
                                      keyboardType:UInt32 = UInt32(LMGetKbdType())) -> String {
        if let name = functions[keyCode] ?? specialNames[keyCode] { return name }
        guard let key = UInt16(exactly:keyCode), let source,
              let bytes:Data = KeyboardLayoutResolver.property(source,kTISPropertyUnicodeKeyLayoutData),
              bytes.count >= MemoryLayout<UCKeyboardLayout>.size else { return L10n.format("Tuş %@", String(describing: keyCode)) }
        return bytes.withUnsafeBytes { buffer in
            guard let layout=buffer.baseAddress?.assumingMemoryBound(to:UCKeyboardLayout.self) else { return L10n.format("Tuş %@", String(describing: keyCode)) }
            var state:UInt32=0
            var out=[UniChar](repeating:0,count:8)
            var length=0
            let shift=modifiers & UInt32(shiftKey) != 0 ? UInt32(shiftKey >> 8) : 0
            let result=UCKeyTranslate(layout,key,UInt16(kUCKeyActionDown),shift,keyboardType,
                OptionBits(kUCKeyTranslateNoDeadKeysMask),&state,out.count,&length,&out)
            guard result == noErr, length > 0, length <= out.count else { return L10n.format("Tuş %@", String(describing: keyCode)) }
            return visibleLabel(String(utf16CodeUnits:out,count:length)) ?? L10n.format("Tuş %@", String(describing: keyCode))
        }
    }

    @MainActor static func load(_ defaults: UserDefaults) -> CaptureShortcut? {
        guard let data = defaults.data(forKey: preferenceKey), let value = try? JSONDecoder().decode(Self.self, from: data), value.isValid else { return nil }
        return .init(keyCode:value.keyCode,modifiers:value.modifiers,keyLabel:layoutLabel(keyCode:value.keyCode,modifiers:value.modifiers))
    }
    static func save(_ value: CaptureShortcut?, to defaults: UserDefaults) {
        if let value, value.isValid, let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: preferenceKey) }
        else if value == nil { defaults.removeObject(forKey: preferenceKey) }
    }
}

/// Tests inject registration, release, and dispatch; stale IDs cannot fire.
final class CaptureShortcutRegistration<Token> {
    private let register: (CaptureShortcut, UInt32) -> Result<Token, HotKeyRegistrationError>
    private let release: (Token) -> Bool
    private var owned: (chord: CaptureShortcut, id: UInt32, token: Token)?
    private var generation: UInt32 = 0
    private var accepting = false
    private var held = false
    var active: Bool { accepting && owned != nil }
    var activeChord:CaptureShortcut? { accepting ? owned?.chord:nil }
    func isCurrent(id:UInt32)->Bool { accepting && owned?.id==id }
    init(register: @escaping (CaptureShortcut, UInt32) -> Result<Token, HotKeyRegistrationError>, release: @escaping (Token) -> Bool) {
        self.register = register; self.release = release
    }
    func sync(_ desired: CaptureShortcut?, allowed: Bool) -> HotKeyRegistrationError? {
        if allowed, let desired, desired.isValid, let owned, owned.chord == desired, accepting { return nil }
        accepting = false; held = false
        if let owned {
            guard release(owned.token) else { return .release }
            self.owned = nil
        }
        guard allowed, let desired, desired.isValid else { return nil }
        generation &+= 1
        let id = generation
        switch register(desired, id) {
        case .failure(let error): return error
        case .success(let token): owned = (desired,id,token); accepting = true; return nil
        }
    }
    func receive(id: UInt32, pressed: Bool) -> Bool {
        guard accepting, owned?.id == id else { return false }
        if !pressed { held = false; return false }
        guard !held else { return false }
        held = true
        return true
    }
}

@MainActor
final class CaptureHotKeyManager: ObservableObject {
    static let shared = CaptureHotKeyManager()
    @Published private(set) var active = false
    @Published private(set) var error: String?
    private var desired: CaptureShortcut?
    private var paused = false
    private var permitted = false
    private var recording = false
    private var captureSessionActive = false
    private var rearmTask:Task<Void,Never>?
    private var rearmChord:CaptureShortcut?
    private var rearmTicket:UUID?
    private var rearmExpired=false
    private var handler: EventHandlerRef?
    private var startCapture: (() -> Void)?
    var activeChord: CaptureShortcut? { active && !recording && !paused && permitted && !captureSessionActive ? desired : nil }
    var isRecording: Bool { recording }
    private lazy var registration = CaptureShortcutRegistration<EventHotKeyRef>(register: { chord, id in
        var ref: EventHotKeyRef?
        // OS native exclusive registration is the only conflict authority.
        let result = RegisterEventHotKey(chord.keyCode, chord.modifiers,
            EventHotKeyID(signature: CaptureShortcut.signature,id:id), GetEventDispatcherTarget(), UInt32(kEventHotKeyExclusive), &ref)
        guard result == noErr, let ref else { return .failure(.registration(result == noErr ? -1 : result)) }
        return .success(ref)
    }, release: { UnregisterEventHotKey($0) == noErr })

    func start(action: @escaping () -> Void) { startCapture = action }
    func update(_ chord: CaptureShortcut?) { desired = chord; sync() }
    func setPaused(_ value: Bool) { paused = value; sync() }
    func permissionChanged(_ value: Bool) {
        if permitted != value || rearmExpired { permitted=value;sync() }
    }
    /// The configured global chord belongs to the idle workflow, not to
    /// the local editor/selection. An arbitrary chord must not steal the
    /// editor's copy/undo/typing/confirm. Only restore after all own UI ends.
    @discardableResult func setCaptureSessionActive(_ value:Bool)->Bool {
        if captureSessionActive == value { return error == nil }
        captureSessionActive=value
        sync()
        return error == nil
    }
    func beginRecording() -> Bool {
        guard !IsSecureEventInputEnabled() else { error = L10n.text("Güvenli giriş etkin; kısayol kaydedilemez."); return false }
        recording = true
        sync()
        if error != nil { recording = false; return false }
        return true
    }
    func cancelRecording() { if recording { recording = false; sync() } }
    /// If registration fails, keep the old saved chord and attempt to restore
    /// its effective ownership. UI writes the preference only after success.
    func assign(_ chord: CaptureShortcut?) -> String? {
        if let issue = chord?.validationIssue { return issue.message }
        let previous = desired
        desired = chord; recording = false
        // Even without screen permission (or while paused), verify concrete
        // native ownership before saving. Release immediately; never activate
        // a capture action until permission and runtime state allow it.
        if startCapture != nil, let chord, (!permitted || paused || captureSessionActive || keyIsDown(chord)) {
            let issue = registration.sync(chord,allowed:true)
            let releaseIssue = registration.sync(nil,allowed:false)
            if let problem = releaseIssue ?? issue {
                desired = previous
                sync()
                error = Self.registrationMessage(problem)
                return error
            }
        }
        sync()
        if let issue = error {
            desired = previous; sync()
            error = issue + (previous != nil && !active && permitted && !paused && !captureSessionActive ? L10n.text(" Önceki kısayol da etkinleşemedi.") : "")
            return error
        }
        return nil
    }
    func stop() { startCapture = nil; recording = false; captureSessionActive = false; desired = nil; sync() }

    private static func registrationMessage(_ issue:HotKeyRegistrationError) -> String {
        switch issue {
        case .registration(let code): L10n.format("macOS bu kısayolu kaydedemedi (%@); başka bir kısayolla çakışıyor olabilir.", String(describing: code))
        case .release: L10n.text("Önceki kısayol bırakılamadı.")
        }
    }

    private func keyIsDown(_ chord:CaptureShortcut)->Bool {
        guard let code=CGKeyCode(exactly:chord.keyCode) else { return false }
        return CGEventSource.keyState(.combinedSessionState,key:code)
    }

    private func cancelRearm() {
        rearmTask?.cancel();rearmTask=nil;rearmChord=nil;rearmTicket=nil;rearmExpired=false
    }

    private func waitForKeyRelease(_ chord:CaptureShortcut) {
        if rearmChord == chord && rearmTask != nil { return }
        cancelRearm()
        let ticket=UUID();rearmTicket=ticket;rearmChord=chord
        rearmTask=Task { @MainActor [weak self] in
            // At most five seconds of one-key state queries, only for
            // this explicit native lease rearm; no persistent monitor.
            for _ in 0..<100 {
                try? await Task.sleep(for:.milliseconds(50))
                guard !Task.isCancelled,let self,self.rearmTicket==ticket,
                      self.desired==chord else { return }
                if !self.keyIsDown(chord) { self.cancelRearm();self.sync();return }
            }
            guard let self,self.rearmTicket==ticket else { return }
            self.cancelRearm()
            self.rearmExpired=true
            self.error=L10n.text("Kısayol tuşu bırakılmadı. Tuşu bırakıp paneli yeniden aç.")
        }
    }

    private func sync() {
        let requested=startCapture != nil && permitted && !paused && !recording && !captureSessionActive && desired != nil
        let waitingChord:CaptureShortcut? = requested ? desired.flatMap {
            registration.activeChord != $0 && keyIsDown($0) ? $0:nil
        } : nil
        let allowed=requested && waitingChord == nil
        if waitingChord == nil { cancelRearm() }
        if allowed && handler == nil {
            var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                         EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
            var ref: EventHandlerRef?
            let result = InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
                var id = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard status == noErr, id.signature == CaptureShortcut.signature else { return OSStatus(eventNotHandledErr) }
                let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                MainActor.assumeIsolated { CaptureHotKeyManager.shared.receive(id: id.id, pressed: pressed) }
                return noErr
            }, 2, &types, nil, &ref)
            guard result == noErr, let ref else { error = L10n.format("Kısayol kaydedilemedi (%@).", String(describing: result)); active = false; return }
            handler = ref
        }
        let issue=registration.sync(desired,allowed:allowed)
        active = registration.active
        if !allowed || issue != nil, let handler, issue != .release {
            if RemoveEventHandler(handler) == noErr { self.handler = nil }
            else { error = L10n.text("Kısayol dinleyicisi bırakılamadı."); return }
        }
        switch issue {
        case .registration, .release: error = issue.map(Self.registrationMessage)
        case nil: error = nil
        }
        if issue == nil,let waitingChord { waitForKeyRelease(waitingChord) }
        else if issue != nil { cancelRearm() }
    }
    private func receive(id: UInt32, pressed: Bool) {
        guard registration.receive(id:id,pressed:pressed) else { return }
        // Begin after Carbon's callback returns; releasing the handler from
        // its own stack is unnecessary. Revalidate exact registration ID.
        Task { @MainActor [weak self] in
            guard let self,self.registration.isCurrent(id:id),!self.paused,!self.recording,
                  !self.captureSessionActive,!IsSecureEventInputEnabled(),CGPreflightScreenCaptureAccess() else {
                self?.permissionChanged(CGPreflightScreenCaptureAccess());return
            }
            self.startCapture?()
        }
    }
}
