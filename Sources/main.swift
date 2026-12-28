import Cocoa

// Local package verification without launching the menu bar application,
// touching preferences, or requesting Accessibility/Screen Recording.
if CommandLine.arguments.dropFirst().contains("--check-localization") {
    guard L10n.validateCatalogs() else { print("Localization resources invalid"); exit(1) }
    print("selected=\(L10n.language.rawValue)")
    for language in L10n.Language.allCases {
        L10n.$languageOverride.withValue(language) {
            print("\(language.rawValue): \(PanelTab.mouse.title), \(PanelTab.general.title), \(PanelValueFormat.multiplier.formatted(1))")
        }
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
