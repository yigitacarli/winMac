import Cocoa
import ApplicationServices
import CoreGraphics
import Combine

@MainActor
public final class PermissionsManager: ObservableObject {
    public static let shared = PermissionsManager()
    
    @Published public private(set) var hasAccessibilityPermission: Bool = false
    
    private var timer: Timer?
    private var generation: UInt64 = 0
    
    private init() {
        checkPermissions()
        startPolling()
    }
    
    public func checkPermissions() {
        updateTrust(AXIsProcessTrusted())
    }

    private func updateTrust(_ trusted: Bool) {
        if hasAccessibilityPermission != trusted { hasAccessibilityPermission = trusted }
    }

    private func startPolling() {
        guard timer == nil else { return }
        generation &+= 1
        let ticket = generation
        let newTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == ticket, self.timer != nil else { return }
                self.checkPermissions()
            }
        }
        newTimer.tolerance = 0.25
        timer = newTimer
    }

    func stopPolling() {
        generation &+= 1
        timer?.invalidate()
        timer = nil
    }
    
    public func requestAccessibilityPermission() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        updateTrust(trusted)
    }
    
    public func openAccessibilitySettings() {
        requestAccessibilityPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
