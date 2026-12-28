import Foundation

enum HotKeyRegistrationError: Error, Equatable {
    case registration(Int32)
    case release
}

/// Manages only registrations owned by this controller. The injected operations make
/// conflicts and release failures testable without registering system hotkeys.
final class HotKeyRegistrationController<Definition, Token> {
    private let definitions: [Definition]
    private let register: (Definition) -> Result<Token, HotKeyRegistrationError>
    private let unregister: (Token) -> Bool
    private var tokens: [Token] = []
    private var fullyRegistered = false
    var isFullyRegistered: Bool { fullyRegistered }

    init(definitions: [Definition], register: @escaping (Definition) -> Result<Token, HotKeyRegistrationError>, unregister: @escaping (Token) -> Bool) {
        self.definitions = definitions
        self.register = register
        self.unregister = unregister
    }

    func setEnabled(_ enabled: Bool) -> HotKeyRegistrationError? {
        if !tokens.isEmpty {
            if enabled && fullyRegistered { return nil }
            guard releaseAll() else { return .release }
        }
        guard enabled else { return nil }
        for definition in definitions {
            switch register(definition) {
            case .success(let token): tokens.append(token)
            case .failure(let error):
                return releaseAll() ? error : .release
            }
        }
        fullyRegistered = true
        return nil
    }

    func sync(preferenceEnabled: Bool, accessibilityTrusted: Bool) -> HotKeyRegistrationError? {
        setEnabled(preferenceEnabled && accessibilityTrusted)
    }

    private func releaseAll() -> Bool {
        var remaining: [Token] = []
        for token in tokens where !unregister(token) { remaining.append(token) }
        tokens = remaining
        fullyRegistered = false
        return remaining.isEmpty
    }
}
