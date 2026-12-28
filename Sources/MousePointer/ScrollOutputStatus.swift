import Combine

@MainActor
final class ScrollOutputStatus: ObservableObject {
    enum State: Equatable {
        case unavailable
        case ready
        case outputFailure

        var description: String {
            switch self {
            case .unavailable: return L10n.text("Doğrulanmış kaydırma kaynağı yok.")
            case .ready: return L10n.text("Yalnız doğrulanmış fare kaynağı işlenir.")
            case .outputFailure: return L10n.text("Kaydırma çıktısı oluşturulamadı; sonraki giriş yeniden sınanacak.")
            }
        }
    }

    static let shared = ScrollOutputStatus()
    @Published private(set) var state: State = .unavailable
    @Published private(set) var routeLimited = false
    @Published private(set) var controlsAvailable = false
    @Published private(set) var tapActive = false
    @Published private(set) var mainInputTapActive = false
    private var selection: MouseDeviceSelection = .unavailable
    private let senderAvailable: () -> Bool
    private var failed = false

    init(senderAvailable: @escaping () -> Bool = { ScrollHIDSender.isAvailable && ScrollHIDServiceResolver.isAvailable }) {
        self.senderAvailable = senderAvailable
    }

    func setMainInputTapActive(_ active: Bool) { if mainInputTapActive != active { mainInputTapActive = active } }
    func setTapActive(_ active: Bool) {
        if tapActive != active { tapActive = active }
        if !active { setRouteLimited(false) }
        refresh()
    }
    func setRouteLimited(_ limited: Bool) {
        if routeLimited != limited { routeLimited = limited }
    }
    func setSelection(_ value: MouseDeviceSelection) { selection = value; refresh() }
    func markFailed() { failed = true; refresh() }
    func reset() { failed = false; setRouteLimited(false); refresh() }

    private func refresh() {
        let available = tapActive && senderAvailable() && !selection.serviceIDs.isEmpty
        if controlsAvailable != available { controlsAvailable = available }
        let next: State = failed ? .outputFailure : available ? .ready : .unavailable
        if state != next { state = next }
    }
}
