import CoreGraphics
import Foundation

/// A static key-layout table, never a transcript or input-event text.
/// Source keys are logical unmodified ASCII letters; destinations are
/// independently resolved Command equivalents of the same letters.
struct KeyboardLayoutSnapshot: Equatable, Sendable {
    struct Match: Equatable, Sendable {
        let letter: String
        let commandKey: CGKeyCode
    }

    let sourceID: String
    let keyboardType: UInt32
    let matches: [CGKeyCode: Match]

    static func build(sourceID: String, keyboardType: UInt32,
                      translate: (CGKeyCode, Bool) -> String?) -> Self {
        let relevant = Set(KeyboardRemapPolicy.mappings.map(\.letter))
        var plain = [String: [CGKeyCode]](), command = [String: [CGKeyCode]]()
        // Only inspect layout tables. No CGEventGetUnicodeString or
        // user-typed characters, and no media/function key remapping.
        for key in CGKeyCode(0)...127 {
            if let letter = asciiLetter(translate(key, false)), relevant.contains(letter) {
                plain[letter, default: []].append(key)
            }
            if let letter = asciiLetter(translate(key, true)), relevant.contains(letter) {
                command[letter, default: []].append(key)
            }
        }
        var matches = [CGKeyCode: Match]()
        for letter in relevant {
            guard let sources = plain[letter], sources.count == 1,
                  let destinations = command[letter], destinations.count == 1 else { continue }
            matches[sources[0]] = Match(letter: letter, commandKey: destinations[0])
        }
        return .init(sourceID: sourceID, keyboardType: keyboardType, matches: matches)
    }

    private static func asciiLetter(_ text: String?) -> String? {
        guard let text, text.unicodeScalars.count == 1, let scalar = text.unicodeScalars.first,
              (65...90).contains(scalar.value) || (97...122).contains(scalar.value) else { return nil }
        return text.uppercased()
    }

    /// Explicit ANSI fixture, not a production fallback on unknown input
    /// sources. Production always supplies a verified native snapshot.
    static let ansiFixture = Self(sourceID: "fixture.ansi", keyboardType: 40,
        matches: Dictionary(uniqueKeysWithValues: KeyboardRemapPolicy.mappings.map {
            ($0.keyCode, Match(letter: $0.letter, commandKey: $0.keyCode))
        }))
}
