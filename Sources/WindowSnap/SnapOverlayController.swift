import Cocoa

@MainActor
public final class SnapOverlayController {
    public static let shared = SnapOverlayController()
    
    private var box: FootprintWindow?
    private var currentRect: NSRect = .zero
    
    private init() {}
    
    public func showPreview(for rect: NSRect, action: SnapAction = .maximize) {
        if box == nil {
            box = FootprintWindow()
        }
        
        guard let box = box else { return }
        
        if box.isVisible && currentRect.equalTo(rect) && box.alphaValue > 0.6 {
            return
        }
        
        self.currentRect = rect
        
        // Use the exact plan immediately; the fade may animate but the
        // geometry never interpolates to a different snap destination.
        box.setFrame(rect, display: true)
        box.orderFront(nil)
    }
    
    public func hidePreview() {
        guard let box = box, box.isVisible else { return }
        self.currentRect = .zero
        box.orderOut(nil)
    }
}
