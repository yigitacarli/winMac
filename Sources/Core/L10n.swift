import Foundation

/// All winMac-owned UI text uses this catalog. Native AppKit menus/dialogs
/// continue to follow the OS. No preference is written to change language.
enum L10n {
    enum Language: String, CaseIterable, Sendable {
        case en, tr

        static func resolve(_ identifiers: [String]) -> Self {
            guard let first = identifiers.first else { return .en }
            let languageCode = Locale(identifier: first).language.languageCode?.identifier
            return languageCode == "tr" ? .tr : .en
        }

        var locale: Locale { Locale(identifier: self == .tr ? "tr_TR" : "en_US") }
    }

    /// Test-only scoped override; never persisted and no process setting
    /// changes. Native fixture renderers use this for both languages.
    @TaskLocal static var languageOverride: Language?

    private static let systemLanguage: Language = {
        if Bundle.main.bundleIdentifier == "com.winmac.app" {
            // The localized .app bundle honors macOS per-app language choice.
            return Language.resolve(Bundle.main.preferredLocalizations)
        }
        return Language.resolve(Locale.preferredLanguages)
    }()

    static var language: Language { languageOverride ?? systemLanguage }
    static var locale: Locale { language.locale }

    // SwiftPM's generated accessor checks the .app root and a build-machine
    // absolute path. A normal packaged macOS app stores resources in
    // Contents/Resources; never invoke that fatal fallback in a real .app.
    static func packagedResources(in app: Bundle) -> Bundle? {
        guard let url = app.resourceURL?.appendingPathComponent("WinMac_WinMac.bundle", isDirectory: true)
        else { return nil }
        return Bundle(url: url)
    }

    private static let resources: Bundle? = {
        if Bundle.main.bundleURL.pathExtension == "app" {
            return packagedResources(in: Bundle.main)
        }
        return Bundle.module
    }()

    private static let catalogs: [Language: Bundle] = Dictionary(uniqueKeysWithValues:
        Language.allCases.compactMap { language in
            guard let url = resources?.url(forResource: language.rawValue, withExtension: "lproj"),
                  let bundle = Bundle(url: url) else { return nil }
            return (language, bundle)
        })

    static func text(_ key: String) -> String {
        let english = catalogs[.en]?.localizedString(forKey: key, value: key, table: nil) ?? key
        return catalogs[language]?.localizedString(forKey: key, value: english, table: nil) ?? english
    }

    /// Package smoke-check: both actual resource tables must be readable,
    /// contain identical keys, and preserve the format placeholders.
    static func validateCatalogs() -> Bool {
        func table(_ language: Language) -> [String: String]? {
            guard let url = catalogs[language]?.url(forResource: "Localizable", withExtension: "strings"),
                  let data = try? Data(contentsOf: url),
                  let values = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                  let strings = values as? [String: String], !strings.isEmpty else { return nil }
            return strings
        }
        guard let en = table(.en), let tr = table(.tr), Set(en.keys) == Set(tr.keys) else { return false }
        return en.allSatisfy { key, value in
            guard let turkish = tr[key], !value.isEmpty, !turkish.isEmpty else { return false }
            return value.components(separatedBy: "%@").count == turkish.components(separatedBy: "%@").count
        }
    }

    static func format(_ key: String, _ values: CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: values)
    }
}
