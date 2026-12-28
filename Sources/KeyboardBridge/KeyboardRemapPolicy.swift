import CoreGraphics

enum KeyboardRemapPolicy {
    struct Mapping {
        let keyCode: CGKeyCode
        let letter: String
        let labelKey: String
        var label: String { L10n.text(labelKey) }
    }

    // Authoritative semantic letters/labels and ANSI reference codes.
    // Production physical mappings come from KeyboardLayoutSnapshot.
    static let mappings: [Mapping] = [
        .init(keyCode: 8, letter: "C", labelKey: "Kopyala"),
        .init(keyCode: 9, letter: "V", labelKey: "Yapıştır"),
        .init(keyCode: 7, letter: "X", labelKey: "Kes"),
        .init(keyCode: 6, letter: "Z", labelKey: "Geri al"),
        .init(keyCode: 0, letter: "A", labelKey: "Tümünü seç"),
        .init(keyCode: 1, letter: "S", labelKey: "Kaydet"),
        .init(keyCode: 3, letter: "F", labelKey: "Bul")
    ]
    static let targetKeys = Set(mappings.map(\.keyCode))

    // The six terminal defaults preserve shell Ctrl behavior, except paste
    // and Ctrl+C with a positively verified text selection. IDEs use
    // the same conservative policy for ambiguous/embedded terminal contexts.
    static let defaultTerminalIDs = [
        "com.apple.Terminal", "com.googlecode.iterm2", "net.kovidgoyal.kitty",
        "com.github.wez.wezterm", "dev.warp.Warp-Stable", "io.alacritty"
    ]
    private static let terminalIDs = Set(defaultTerminalIDs.map { $0.lowercased() })
    private static let ideIDs: Set<String> = [
        "com.apple.dt.xcode", "com.microsoft.vscode", "com.microsoft.vscodeinsiders",
        "com.cursor.cursor", "com.google.antigravity", "dev.zed.zed", "com.sublimetext.4", "com.sublimetext.3"
    ]

    enum ApplicationMode: Equatable {
        case standard, terminal, ide, pasteOnly
        func needsFocus(for letter: String) -> Bool {
            switch self {
            case .standard, .pasteOnly: false
            case .terminal: letter == "C"
            case .ide: letter != "V"
            }
        }
        func allows(_ letter: String, focus: KeyboardFocusEvidence = .unknown) -> Bool {
            if focus.kind == .secure { return false }
            switch self {
            case .standard: return KeyboardRemapPolicy.mappings.contains { $0.letter == letter }
            case .pasteOnly: return letter == "V" // Explicit custom exclusion unchanged.
            case .terminal:
                return letter == "V" || (letter == "C" && focus.selection == .nonempty)
            case .ide:
                if focus.kind == .ordinaryTextField {
                    return KeyboardRemapPolicy.mappings.contains { $0.letter == letter }
                }
                // AXTextArea alone cannot distinguish Monaco editor from
                // embedded xterm. Never guess a shell interrupt/command.
                return letter == "V" || (letter == "C" && focus.selection == .nonempty)
            }
        }
    }

    static func applicationMode(bundleID: String, userExclusions: [String]) -> ApplicationMode {
        let id = bundleID.lowercased()
        if terminalIDs.contains(id) { return .terminal }
        if userExclusions.contains(where: { $0.lowercased() == id }) { return .pasteOnly }
        if ideIDs.contains(id) || id.hasPrefix("com.jetbrains.") ||
            id.hasPrefix("com.microsoft.vscode.") || id.hasPrefix("com.apple.dt.xcode.") ||
            id.hasPrefix("com.sublimetext.") { return .ide }
        return .standard
    }

    // Semantic modifiers plus the device-side flag bits defined by the
    // macOS IOKit IOLLEvent.h NX_DEVICE*KEYMASK constants.
    private static let semanticModifiers: CGEventFlags = [
        .maskShift, .maskControl, .maskAlternate, .maskCommand,
        .maskHelp, .maskSecondaryFn, .maskNumericPad
    ]
    // Caps Lock is a latched capitalization state, not an additional
    // shortcut modifier. Ctrl+C/V must work with Caps Lock on as well.
    // Preserve the alpha-shift and device stateless bits on conversion.
    private static let leftControl: UInt64 = 0x1
    private static let rightControl: UInt64 = 0x2000
    private static let leftCommand: UInt64 = 0x8
    private static let rightCommand: UInt64 = 0x10
    private static let otherDeviceModifiers: UInt64 = 0x7e

    static func isPureControl(_ flags: CGEventFlags) -> Bool {
        flags.intersection(semanticModifiers) == .maskControl &&
            flags.rawValue & otherDeviceModifiers == 0
    }

    /// A layout lookup is necessary only for a fresh pure Ctrl press
    /// or an already-held translated chord that needs transition checks.
    /// Ordinary typing and orphan repeats/releases do not query TIS.
    static func needsLayoutLookup(enabled: Bool, hasHeld: Bool, type: CGEventType,
                                  flags: CGEventFlags, repeatEvent: Bool, marker: Int64) -> Bool {
        if hasHeld { return true }
        return enabled && type == .keyDown && !repeatEvent && marker == 0 && isPureControl(flags)
    }

    static func commandSideBits(forControl flags: CGEventFlags) -> UInt64 {
        var result: UInt64 = 0
        if flags.rawValue & leftControl != 0 { result |= leftCommand }
        if flags.rawValue & rightControl != 0 { result |= rightCommand }
        return result
    }

    static func bridgedFlags(_ flags: CGEventFlags, commandSideBits: UInt64) -> CGEventFlags {
        var raw = flags.rawValue & ~(CGEventFlags.maskControl.rawValue | leftControl | rightControl)
        raw |= CGEventFlags.maskCommand.rawValue | commandSideBits
        return CGEventFlags(rawValue: raw)
    }
}
