import AppKit

@MainActor
class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Live transparent selection UI. No image is captured or stored here.
@MainActor
final class CaptureSelectionView: NSView {
    let display: CaptureDisplay
    let selected: (CaptureRegion) -> Void
    let cancelled: () -> Void
    private var drag: CaptureSelectionDrag?
    private var keyboard: CaptureKeyboardSelection?
    private var previousDamage: [CGRect]?
    private var previousBounds: CGRect = .null
    private(set) var lastInvalidatedArea: CGFloat = 0
    private lazy var confirmButton = NSButton(title: L10n.text("Alanı seç ↵"), target: self, action: #selector(confirmFromButton))

    init(display: CaptureDisplay, selected: @escaping (CaptureRegion) -> Void,
         cancelled: @escaping () -> Void) {
        self.display = display
        self.selected = selected
        self.cancelled = cancelled
        super.init(frame: CGRect(origin: .zero, size: display.frame.size))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.text("Ekran görüntüsü için alan seç"))
        setAccessibilityHelp(L10n.text("Fare ile sürükle veya Boşluk ile başla. Seçili alanı sürükleyerek taşı, kenarlardan boyutlandır. Oklar taşır, Shift ve oklar boyutu değiştirir, Option hassas ayar. Alanı seç veya Enter onaylar, Escape iptal."))
        confirmButton.bezelStyle = .rounded
        confirmButton.controlSize = .regular
        updateConfirmAccent()
        confirmButton.setAccessibilityLabel(L10n.text("Seçili alanı onayla"))
        confirmButton.isHidden = true
        addSubview(confirmButton)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }
    private func updateConfirmAccent() {
        let dark=WinMacAccentPalette.dark(effectiveAppearance)
        confirmButton.bezelColor=WinMacAccentPalette.prominentColor(dark:dark)
        confirmButton.attributedTitle=NSAttributedString(string:L10n.text("Alanı seç ↵"),
            attributes:[.foregroundColor:WinMacAccentPalette.prominentInk(dark:dark),
                        .font:confirmButton.font ?? NSFont.systemFont(ofSize:NSFont.systemFontSize)])
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateConfirmAccent()
    }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cancelOperation(_ sender: Any?) { cancelled() }
    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command,.control,.option,.shift])
        if event.keyCode == 53 { if !event.isARepeat { cancelled() }; return }
        guard !flags.contains(.command), !flags.contains(.control) else { super.keyDown(with: event); return }
        if event.keyCode == 49, flags.isEmpty, !event.isARepeat { startKeyboardSelection(); return }
        if (event.keyCode == 36 || event.keyCode == 76), flags.isEmpty, !event.isARepeat {
            confirmKeyboardSelection(); return
        }
        let direction: CaptureKeyboardSelection.Direction? = switch event.keyCode {
        case 123: .left
        case 124: .right
        case 125: .down
        case 126: .up
        default: nil
        }
        if let direction, keyboard != nil {
            adjustKeyboardSelection(direction, resize: flags.contains(.shift), fine: flags.contains(.option))
            return
        }
        super.keyDown(with: event)
    }

    @discardableResult func startKeyboardSelection() -> Bool {
        guard keyboard == nil, let selection = CaptureKeyboardSelection(display: display) else { return keyboard != nil }
        drag = nil; keyboard = selection
        selectionChanged(); return true
    }
    @discardableResult func adjustKeyboardSelection(_ direction: CaptureKeyboardSelection.Direction, resize: Bool, fine: Bool = false) -> Bool {
        guard drag == nil, keyboard != nil else { return false }
        keyboard?.adjust(direction, resize: resize, fine: fine); selectionChanged(); return true
    }
    @discardableResult func confirmKeyboardSelection() -> Bool {
        guard drag == nil, let region = keyboard?.region else { return false }
        keyboard = nil; selectionChanged(); selected(region); return true
    }
    @objc private func confirmFromButton() { _ = confirmKeyboardSelection() }
    private func selectionChanged() {
        let nextDamage=damageRects()
        if let previous=previousDamage, previousBounds == bounds {
            var dirty=CGRect.null
            for rect in previous + nextDamage { dirty=dirty.union(rect) }
            dirty=dirty.intersection(bounds)
            lastInvalidatedArea=dirty.isNull ? 0 : dirty.width*dirty.height
            if !dirty.isNull { setNeedsDisplay(dirty) }
        } else {
            lastInvalidatedArea=bounds.width*bounds.height
            needsDisplay = true
        }
        previousDamage=nextDamage; previousBounds=bounds
        if drag == nil, let r = keyboard?.region?.sourceRect {
            let w: CGFloat = min(max(0, bounds.width-8), max(96,confirmButton.fittingSize.width+6)), h: CGFloat = min(28, max(0,bounds.height-8))
            let x = max(4,min(bounds.width-w-4,r.maxX-w))
            let below = r.maxY+8
            let y = below+h <= bounds.height-4 ? below : max(4,r.minY-h-8)
            confirmButton.frame = CGRect(x:x,y:y,width:w,height:h)
            confirmButton.isHidden = false
        } else { confirmButton.isHidden = true }
        if window != nil { NSAccessibility.post(element: self, notification: .valueChanged) }
    }
    override func accessibilityValue() -> Any? {
        guard let region = keyboard?.region else { return L10n.text("Alan seçilmedi") }
        return L10n.format("X %@, Y %@; %@ çarpı %@ piksel; Enter ile seç", String(describing: Int(region.sourceRect.minX * display.scale)), String(describing: Int(region.sourceRect.minY * display.scale)), String(describing: region.pixelWidth), String(describing: region.pixelHeight))
    }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let cancel = NSAccessibilityCustomAction(name: L10n.text("İptal")) { [weak self] in self?.cancelled(); return self != nil }
        guard keyboard != nil else {
            return [NSAccessibilityCustomAction(name: L10n.text("Klavye ile alan seçmeye başla")) { [weak self] in self?.startKeyboardSelection() ?? false }, cancel]
        }
        let commands: [(String, CaptureKeyboardSelection.Direction, Bool)] = [
            (L10n.text("Sola taşı"), .left, false), (L10n.text("Sağa taşı"), .right, false), (L10n.text("Yukarı taşı"), .up, false), (L10n.text("Aşağı taşı"), .down, false),
            (L10n.text("Genişliği azalt"), .left, true), (L10n.text("Genişliği artır"), .right, true), (L10n.text("Yüksekliği azalt"), .up, true), (L10n.text("Yüksekliği artır"), .down, true)]
        return commands.map { name, direction, resize in
            NSAccessibilityCustomAction(name: name) { [weak self] in self?.adjustKeyboardSelection(direction, resize: resize) ?? false }
        } + [NSAccessibilityCustomAction(name: L10n.text("Seçili alanı onayla")) { [weak self] in self?.confirmKeyboardSelection() ?? false }, cancel]
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        beginSelection(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseDragged(with event: NSEvent) {
        updateSelection(to: convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        finishSelection(at: convert(event.locationInWindow, from: nil))
    }

    func beginSelection(at point: CGPoint) {
        drag = CaptureSelectionDrag.begin(at:point,retained:keyboard?.rect)
        if drag?.mode == .replace { keyboard = nil }
        selectionChanged()
    }
    func updateSelection(to point: CGPoint) {
        guard let drag else { return }
        keyboard = drag.selection(at:point,display:display)
        selectionChanged()
    }
    func finishSelection(at point: CGPoint) {
        guard drag != nil else { return }
        updateSelection(to:point)
        drag = nil
        // Mouse release retains a region; only explicit confirmation crops.
        selectionChanged()
    }

    override func draw(_ dirtyRect: NSRect) {
        // Clearing the previous shade is essential when the transparent
        // selection hole moves/resizes in the retained window surface.
        // In the live, separately layer-backed shade, clear only this layer.
        // An unshown composite cache flattens sibling views into one context;
        // leave its already drawn synthetic backdrop intact in that fixture.
        if window != nil || superview == nil { NSGraphicsContext.current?.cgContext.clear(dirtyRect) }
        let region = keyboard?.region
        let shade = NSBezierPath(rect: bounds)
        if let region { shade.appendRect(region.sourceRect); shade.windingRule = .evenOdd }
        NSColor.black.withAlphaComponent(0.36).setFill()
        shade.fill()
        if let region {
            NSColor.black.setStroke()
            let border = NSBezierPath(rect: region.sourceRect.insetBy(dx: -0.5, dy: -0.5))
            border.lineWidth = 3; border.stroke()
            NSColor.white.setStroke(); border.lineWidth = 1; border.stroke()
            let (title,point)=sizeChip(region)
            chip(title,near:point)
            if drag == nil {
                let r = region.sourceRect
                let points = [CGPoint(x:r.minX,y:r.minY),CGPoint(x:r.midX,y:r.minY),CGPoint(x:r.maxX,y:r.minY),
                              CGPoint(x:r.minX,y:r.midY),CGPoint(x:r.maxX,y:r.midY),
                              CGPoint(x:r.minX,y:r.maxY),CGPoint(x:r.midX,y:r.maxY),CGPoint(x:r.maxX,y:r.maxY)]
                for point in points {
                    let handle = NSBezierPath(rect:CGRect(x:point.x-3,y:point.y-3,width:6,height:6))
                    NSColor.white.setFill(); handle.fill(); NSColor.black.setStroke(); handle.lineWidth=1; handle.stroke()
                }
            }
        }
        if let (title,point)=instructionChip(region:region) { chip(title,near:point) }
    }

    private var chipAttributes:[NSAttributedString.Key:Any] {
        [.font:NSFont.systemFont(ofSize:12,weight:.medium),.foregroundColor:NSColor.white]
    }
    private func chipRect(_ title:String,near point:CGPoint)->CGRect {
        let available=max(1,bounds.width-20)
        let size=(title as NSString).boundingRect(with:CGSize(width:available,height:max(1,bounds.height-16)),
            options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:chipAttributes).size
        let w=min(available,ceil(size.width)),h=min(max(1,bounds.height-16),ceil(size.height))
        return CGRect(x:max(4,min(bounds.width-w-16,point.x)),y:max(4,min(bounds.height-h-12,point.y)),
            width:w+12,height:h+8)
    }
    private func sizeChip(_ region:CaptureRegion)->(String,CGPoint) {
        let r=region.sourceRect
        return ("\(region.pixelWidth) × \(region.pixelHeight) px",
            CGPoint(x:r.minX,y:r.minY>=55 ? r.minY-25:r.minY+8))
    }
    private func instructionChip(region:CaptureRegion?)->(String,CGPoint)? {
        if region == nil { return (L10n.text("Sürükle veya Boşluk: alan seç · Esc: İptal"),CGPoint(x:bounds.midX-135,y:48)) }
        guard drag == nil else { return nil }
        return (bounds.width>=460 ? L10n.text("İçten taşı · Kenardan boyutlandır · Enter: seç · Esc: iptal"):L10n.text("Taşı · Boyutlandır · Enter / Esc"),
            CGPoint(x:bounds.midX-160,y:8))
    }
    private func damageRects()->[CGRect] {
        let region=keyboard?.region
        var result=[CGRect]()
        if let region {
            result.append(region.sourceRect.insetBy(dx:-4,dy:-4))
            let (title,point)=sizeChip(region)
            result.append(chipRect(title,near:point).insetBy(dx:-1,dy:-1))
        }
        if let (title,point)=instructionChip(region:region) {
            result.append(chipRect(title,near:point).insetBy(dx:-1,dy:-1))
        }
        return result
    }
    private func chip(_ title:String,near point:CGPoint) {
        let rect=chipRect(title,near:point)
        NSColor.black.withAlphaComponent(0.83).setFill()
        NSBezierPath(roundedRect:rect,xRadius:5,yRadius:5).fill()
        (title as NSString).draw(with:rect.insetBy(dx:6,dy:4),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:chipAttributes)
    }
}

/// The snapshot is a static image layer underneath the interactive shade.
/// Dragging changes only the selection view; the full image is not recreated
/// or re-rendered on every mouse event. Both disappear together at crop/cancel.
@MainActor
final class CaptureFrozenCanvas: NSView {
    let selection: CaptureSelectionView
    init(display: CaptureDisplay, image: CGImage, selected: @escaping (CaptureRegion) -> Void, cancelled: @escaping () -> Void) {
        selection = CaptureSelectionView(display: display, selected: selected, cancelled: cancelled)
        super.init(frame: CGRect(origin: .zero, size: display.frame.size))
        wantsLayer = true
        let background = NSImageView(frame: bounds)
        background.image = NSImage(cgImage: image, size: bounds.size)
        background.imageScaling = .scaleAxesIndependently
        background.wantsLayer = true
        background.autoresizingMask = [.width, .height]
        addSubview(background)
        selection.frame = bounds
        selection.wantsLayer = true
        selection.autoresizingMask = [.width, .height]
        addSubview(selection)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }
}
