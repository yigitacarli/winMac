import Foundation
import CoreGraphics

/// A focus identity includes the process incarnation, not only the bundle ID.
struct KeyboardTarget: Equatable {
    let pid: Int32
    let launchDate: Date
    let bundleID: String

    static func make(pid: Int32, launchDate: Date?, bundleID: String?) -> Self? {
        guard pid > 0, let launchDate, let bundleID, !bundleID.isEmpty else { return nil }
        return .init(pid: pid, launchDate: launchDate, bundleID: bundleID)
    }
}

/// Remaps only the seven command chords in place. No posting, clipboard
/// access, recording, logging, synthetic releases or deferred system actions.
public final class CtrlToCmdMapper: @unchecked Sendable {
    public static let shared = CtrlToCmdMapper()

    private struct HeldMapping {
        let commandSideBits: UInt64
        let commandKey: CGKeyCode
        let contextSensitive: Bool
        var drainOnly = false
    }

    private let lock = NSLock()
    private var context: KeyboardTarget?
    private var mode: KeyboardRemapPolicy.ApplicationMode?
    private var layout: KeyboardLayoutSnapshot?
    static let convertedEventMarker: Int64 = 0x574D4B4559425231
    // Transient state for mapped presses only, limited to seven keys. A
    // pass-through press has no entry, so its repeats/releases also pass.
    private var held: [CGKeyCode: HeldMapping] = [:]

    init() {}

    var hasPendingRelease: Bool { lock.withLock { !held.isEmpty } }

    /// Native capture wins on a new, exact registered press; never retain
    /// an old translation for this physical key. Existing mapped repeats and
    /// releases keep their own pairing if assignment changed mid-hold.
    func passToNativeCapture(_ event: CGEvent, chord: CaptureShortcut?) -> Bool {
        guard let chord, chord.matches(event),
              let key = CGKeyCode(exactly:event.getIntegerValueField(.keyboardEventKeycode)) else { return false }
        return lock.withLock {
            if event.type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                held.removeValue(forKey:key)
                return true
            }
            return held[key] == nil
        }
    }

    func hasMappedPress(_ event: CGEvent) -> Bool {
        guard let key = CGKeyCode(exactly:event.getIntegerValueField(.keyboardEventKeycode)) else { return false }
        return lock.withLock { held[key] != nil }
    }

    func reset() {
        lock.withLock {
            context = nil
            mode = nil
            layout = nil
            held.removeAll()
        }
    }

    /// When the preference is turned off in the same live target, finish
    /// previously mapped releases but do not map new downs or repeats.
    /// Re-enabling before release does not revive a drained mapping.
    func featureToggled(enabled: Bool) {
        guard !enabled else { return }
        lock.withLock {
            for key in Array(held.keys) { held[key]?.drainOnly = true }
        }
    }

    func handleKeyEvent(_ event: CGEvent, defaults: UserDefaults,
                        target: @autoclosure () -> KeyboardTarget?, trusted: Bool,
                        layout incomingLayout: KeyboardLayoutSnapshot?,
                        secureInput: Bool = false,
                        focusLookup: (KeyboardTarget) -> KeyboardFocusEvidence = { _ in .unknown },
                        suppressRepeat: () -> Void = {}) -> CGEvent {
        guard trusted, !secureInput else { reset(); return event }
        guard event.type == .keyDown || event.type == .keyUp else { return event }
        // We never post synthetic events. Still recognize an already
        // transformed event if another hook routes it back, and don't
        // overwrite metadata on foreign-tagged events.
        let marker = event.getIntegerValueField(.eventSourceUserData)
        if marker == Self.convertedEventMarker { return event }
        if marker != 0 { reset(); return event }
        guard let incomingLayout else { reset(); return event }
        let raw = event.getIntegerValueField(.keyboardEventKeycode)
        guard let key = CGKeyCode(exactly: raw) else { reset(); return event }
        let relevant = lock.withLock {
            if layout != incomingLayout {
                layout = incomingLayout
                context = nil
                mode = nil
                held.removeAll()
            }
            return incomingLayout.matches[key] != nil || !held.isEmpty
        }
        guard relevant else { return event }

        let enabled = FeatureDefaults.keyboardEnabled(defaults)
        if !enabled, lock.withLock({ held.isEmpty }) {
            reset()
            return event
        }
        let recipient = target()
        let explicitPID = event.getIntegerValueField(.eventTargetUnixProcessID)
        let exceptions = defaults.stringArray(forKey: "excludedAppsForCtrl") ?? KeyboardRemapPolicy.defaultTerminalIDs
        // Resolve focus outside the mapper lock; remote AX calls can pump
        // the run loop. Only new eligible context-sensitive chords query.
        let nextMode = recipient.map { KeyboardRemapPolicy.applicationMode(bundleID: $0.bundleID, userExclusions: exceptions) }
        let match = incomingLayout.matches[key]
        let freshDown = event.type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0
        let focus: KeyboardFocusEvidence
        if enabled, freshDown, KeyboardRemapPolicy.isPureControl(event.flags),
           let recipient, explicitPID == 0 || explicitPID == Int64(recipient.pid),
           let nextMode, let match, nextMode.needsFocus(for: match.letter) {
            focus = focusLookup(recipient)
        } else { focus = .unknown }

        func convert(_ mapping: HeldMapping) {
            event.setIntegerValueField(.keyboardEventKeycode, value: Int64(mapping.commandKey))
            event.flags = KeyboardRemapPolicy.bridgedFlags(event.flags, commandSideBits: mapping.commandSideBits)
        }

        return lock.withLock {
            guard layout == incomingLayout,
                  let recipient, let nextMode, explicitPID == 0 || explicitPID == Int64(recipient.pid) else {
                context = nil
                mode = nil
                held.removeAll()
                return event
            }
            if context != recipient || mode != nextMode {
                context = recipient
                mode = nextMode
                held.removeAll()
            }
            if !enabled {
                for key in Array(held.keys) { held[key]?.drainOnly = true }
            }

            if event.type == .keyUp {
                if let mapping = held.removeValue(forKey: key) { convert(mapping) }
                return event
            }

            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
                guard let mapping = held[key], KeyboardRemapPolicy.isPureControl(event.flags) else { return event }
                if mapping.contextSensitive {
                    // A selected-copy/editor press was authorized once.
                    // Do not emit repeated commands into a changed focused
                    // element, or leak an unconverted Ctrl+C repeat as SIGINT.
                    // Also while the feature is disabled and its release
                    // drains: the owned physical press must not become SIGINT.
                    suppressRepeat()
                    return event
                }
                guard enabled, !mapping.drainOnly else { return event }
                convert(mapping)
                return event
            }

            // A new non-repeat down replaces any lost release evidence.
            held.removeValue(forKey: key)
            guard enabled, let match, nextMode.allows(match.letter, focus: focus),
                  KeyboardRemapPolicy.isPureControl(event.flags) else { return event }
            let mapping = HeldMapping(commandSideBits: KeyboardRemapPolicy.commandSideBits(forControl: event.flags),
                                      commandKey: match.commandKey, contextSensitive: nextMode.needsFocus(for: match.letter))
            held[key] = mapping
            convert(mapping)
            return event
        }
    }
}
