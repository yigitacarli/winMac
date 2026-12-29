import AppKit
import QuartzCore
import SwiftUI

/// A single native accent indicator behind six independent semantic buttons.
/// Only its horizontal position is animated; hosting/popover resize cannot
/// animate the indicator vertically or move the actual hit lanes.
struct PanelSelectionSurface: NSViewRepresentable {
    let tab: PanelTab
    let reduceMotion: Bool

    func makeNSView(context: Context) -> SlidingSelectionView {
        let view = SlidingSelectionView()
        view.configure(tab: tab, reduceMotion: reduceMotion)
        return view
    }

    func updateNSView(_ nsView: SlidingSelectionView, context: Context) {
        nsView.configure(tab: tab, reduceMotion: reduceMotion)
    }
}

@MainActor
final class SlidingSelectionView: NSView {
    static let animationKey = "winmac.selection.horizontal"
    private let plate = CALayer()
    private var selectedTab: PanelTab?
    private var reduceMotion = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        plate.cornerRadius = 1.5
        plate.bounds = CGRect(x: 0, y: 0, width: PanelRailMetrics.plateWidth, height: PanelRailMetrics.plateHeight)
        layer?.addSublayer(plate)
        setAccessibilityElement(false)
        updateColor()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: PanelRailMetrics.laneWidth * CGFloat(PanelTab.allCases.count), height: PanelRailMetrics.height)
    }

    /// Test-visible model geometry and animation metadata, never private
    /// WindowServer data or another app's content.
    var plateCenter: CGPoint { plate.position }
    var horizontalAnimation: CABasicAnimation? { plate.animation(forKey: Self.animationKey) as? CABasicAnimation }

    func configure(tab: PanelTab, reduceMotion: Bool) {
        let changed = selectedTab != nil && selectedTab != tab
        // If an animation has not yet produced a presentation frame, its
        // start point (not its pending destination) is the last visible one.
        let previous = plate.presentation()?.position.x ??
            (horizontalAnimation?.fromValue as? NSNumber).map { CGFloat(truncating: $0) } ??
            plate.position.x
        selectedTab = tab
        self.reduceMotion = reduceMotion
        let target = PanelRailMetrics.plateOffset(for: tab) + PanelRailMetrics.plateWidth / 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plate.position = CGPoint(x: target, y: PanelRailMetrics.indicatorCenterY)
        if reduceMotion || window == nil {
            plate.removeAnimation(forKey: Self.animationKey)
        } else if changed {
            // Always cancel the old motion, even when a rapid return lands at
            // the exact currently presented x. Never travel to a stale tab.
            plate.removeAnimation(forKey: Self.animationKey)
            if previous != target {
                let animation = CABasicAnimation(keyPath: "position.x")
                animation.fromValue = previous
                animation.toValue = target
                animation.duration = PanelRailMetrics.selectionDuration
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                plate.add(animation, forKey: Self.animationKey)
            }
        }
        CATransaction.commit()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Vertical placement follows the fixed-height rail, but never animates.
        plate.position.y = PanelRailMetrics.indicatorCenterY
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plate.isHidden = window == nil
        if window == nil { plate.removeAnimation(forKey: Self.animationKey) }
        CATransaction.commit()
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
        needsDisplay = true
    }

    private func updateColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            plate.backgroundColor = self.indicatorColor.cgColor
            plate.borderColor = self.indicatorBorder.cgColor
            plate.borderWidth = self.indicatorBorder.alphaComponent == 0 ? 0 : 0.65
            plate.isHidden = window == nil
            CATransaction.commit()
        }
    }

    private var indicatorColor: NSColor {
        let name=effectiveAppearance.bestMatch(from:[.darkAqua,.aqua,.accessibilityHighContrastDarkAqua,.accessibilityHighContrastAqua])
        let dark = name == .darkAqua || name == .accessibilityHighContrastDarkAqua
        let contrast = name == .accessibilityHighContrastAqua || name == .accessibilityHighContrastDarkAqua
        return contrast ? PanelRailPalette.selectedIcon(dark:dark,highContrast:true) : WinMacAccentPalette.color(dark:dark)
    }

    private var indicatorBorder: NSColor {
        WinMacAccentPalette.dark(effectiveAppearance) ? .clear : WinMacAccentPalette.readableInk(dark:false)
    }

    override func draw(_ dirtyRect: NSRect) {
        // Unshown SwiftUI snapshot fixtures are not composited by WindowServer.
        // Draw the same final model rectangle when no native window exists.
        guard window == nil, let selectedTab else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let rect = NSRect(x: PanelRailMetrics.plateOffset(for: selectedTab),
                              y: PanelRailMetrics.indicatorCenterY - PanelRailMetrics.plateHeight / 2,
                              width: PanelRailMetrics.plateWidth, height: PanelRailMetrics.plateHeight)
            indicatorColor.setFill()
            let path=NSBezierPath(roundedRect: rect.insetBy(dx:0.35,dy:0.35), xRadius: 1.2, yRadius: 1.2)
            path.fill()
            indicatorBorder.setStroke(); path.lineWidth=0.65; path.stroke()
        }
    }
}
