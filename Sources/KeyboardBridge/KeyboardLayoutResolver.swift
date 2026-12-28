import Carbon
import CoreGraphics
import Foundation
import Combine

/// Public TIS/UCKeyTranslate read-only layout metadata. Main tap owner
/// caches only the seven semantic mappings for each observed keyboard
/// type and invalidates on source change. Never changes the input source.
@MainActor
final class KeyboardLayoutResolver: ObservableObject {
    static let shared = KeyboardLayoutResolver()
    private var currentID: String?
    private var cache = [UInt32: KeyboardLayoutSnapshot]()
    private var unavailableTypes = Set<UInt32>()
    @Published private(set) var coverageLimited = false

    private func updateCoverage(_ value: Bool) {
        if coverageLimited != value { coverageLimited = value }
    }

    func invalidate(markLimited: Bool = false) {
        currentID = nil
        cache.removeAll()
        unavailableTypes.removeAll()
        updateCoverage(markLimited)
    }

    func snapshot(rawType: Int64) -> KeyboardLayoutSnapshot? {
        let type: UInt32
        if (1...255).contains(rawType) {
            type = UInt32(rawType)
        } else if rawType == 0, LMGetKbdType() > 0 {
            type = UInt32(LMGetKbdType())
        } else {
            invalidate(markLimited: true)
            return nil
        }

        // The actual selected source, not the last Latin keyboard layout
        // underlying an IME. An unsupported input method passes through.
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id: String = Self.property(source, kTISPropertyInputSourceID),
              let sourceType: String = Self.property(source, kTISPropertyInputSourceType),
              sourceType == (kTISTypeKeyboardLayout as String) else {
            invalidate(markLimited: true)
            return nil
        }
        if id != currentID {
            currentID = id
            cache.removeAll()
            unavailableTypes.removeAll()
        }
        if let saved = cache[type] { updateCoverage(saved.matches.count != 7); return saved }
        if unavailableTypes.contains(type) { updateCoverage(true); return nil }
        guard let snapshot = Self.snapshot(source: source, keyboardType: type) else {
            if unavailableTypes.count >= 8 { unavailableTypes.removeAll() }
            unavailableTypes.insert(type)
            updateCoverage(true)
            return nil
        }
        // Small cap; real HID keyboard types are stable, but a malformed
        // harness must not accumulate arbitrary tables during a session.
        if cache.count >= 8 { cache.removeAll() }
        cache[type] = snapshot
        updateCoverage(snapshot.matches.count != 7)
        return snapshot
    }

    static func property<T>(_ source: TISInputSource, _ key: CFString) -> T? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? T
    }

    /// Also used by isolated tests with system-provided, non-selected
    /// layouts. No TISSelectInputSource call is made.
    static func snapshot(source: TISInputSource, keyboardType: UInt32) -> KeyboardLayoutSnapshot? {
        guard let id: String = property(source, kTISPropertyInputSourceID),
              let sourceType: String = property(source, kTISPropertyInputSourceType),
              sourceType == (kTISTypeKeyboardLayout as String),
              let bytes: Data = property(source, kTISPropertyUnicodeKeyLayoutData),
              bytes.count >= MemoryLayout<UCKeyboardLayout>.size else { return nil }
        return bytes.withUnsafeBytes { buffer in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            return KeyboardLayoutSnapshot.build(sourceID: id, keyboardType: keyboardType) { key, command in
                var state: UInt32 = 0
                var output = [UniChar](repeating: 0, count: 8)
                var length = 0
                let result = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown),
                    command ? UInt32(cmdKey >> 8) : 0, keyboardType,
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &state,
                    output.count, &length, &output)
                guard result == noErr, state == 0, length == 1 else { return nil }
                return String(utf16CodeUnits: output, count: length)
            }
        }
    }
}
