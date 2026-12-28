import ServiceManagement

enum LoginItemStatus {
    static func isRegistered(_ status: SMAppService.Status) -> Bool {
        status == .enabled || status == .requiresApproval
    }

    static func message(_ status: SMAppService.Status, requested: Bool) -> String {
        switch status {
        case .enabled: return requested ? L10n.text("Sistemde etkin") : L10n.text("Tercih kapalı, ancak sistemde etkin")
        case .requiresApproval: return requested ? L10n.text("Sistem ayarlarında onay bekliyor") : L10n.text("Tercih kapalı, ancak sistem kaydı bekliyor")
        case .notRegistered: return requested ? L10n.text("Sistemde kayıtlı değil") : L10n.text("Sistemde kapalı")
        case .notFound: return L10n.text("Başlangıç servisi bulunamadı")
        @unknown default: return L10n.text("Başlangıç durumu doğrulanamadı")
        }
    }
}


/// An isolated settings suite has no login-item side effects unless it is
/// explicitly given a fake boundary. The real adapter is used only by the app.
@MainActor
struct LoginItemActions {
    let status: () -> SMAppService.Status
    let setEnabled: (Bool) throws -> Void

    static let system = LoginItemActions(
        status: { SMAppService.mainApp.status },
        setEnabled: { enabled in
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        }
    )
}
