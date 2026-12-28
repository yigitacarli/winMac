import CoreGraphics
import Foundation

/// Screen-local, top-left point coordinates translated to an inward-rounded
/// backing-pixel rectangle. Never requests pixels outside the chosen area.
struct CaptureDisplay: Equatable, Sendable {
    let id: CGDirectDisplayID
    let frame: CGRect // Cocoa global coordinates, bottom-left
    let scale: CGFloat
    var rotation: Double = 0
}

struct CaptureRegion: Equatable, Sendable {
    let display: CaptureDisplay
    let sourceRect: CGRect // ScreenCaptureKit display-local top-left points
    let pixelWidth: Int
    let pixelHeight: Int

    init?(display: CaptureDisplay, from: CGPoint, to: CGPoint) {
        guard display.scale.isFinite, display.scale > 0, display.scale <= 4,
              display.frame.width.isFinite, display.frame.height.isFinite,
              display.frame.width > 0, display.frame.height > 0,
              [from.x, from.y, to.x, to.y].allSatisfy(\.isFinite) else { return nil }
        let raw = CGRect(x: min(from.x, to.x), y: min(from.y, to.y),
                         width: abs(to.x - from.x), height: abs(to.y - from.y))
        let clipped = raw.intersection(CGRect(origin: .zero, size: display.frame.size))
        guard !clipped.isNull, clipped.width >= 3, clipped.height >= 3 else { return nil }
        let s = display.scale
        let x = ceil(clipped.minX * s), y = ceil(clipped.minY * s)
        let w = floor(clipped.maxX * s) - x, h = floor(clipped.maxY * s) - y
        // Limit memory exposure and guard conversion to integers.
        guard w >= 1, h >= 1, w <= 16384, h <= 16384, w * h <= 32_000_000 else { return nil }
        self.display = display
        sourceRect = CGRect(x: x / s, y: y / s, width: w / s, height: h / s)
        pixelWidth = Int(w)
        pixelHeight = Int(h)
    }
}

struct CaptureForegroundIdentity: Equatable, Sendable {
    let pid: pid_t
    let launch: Date
}

enum CaptureInvocationGate {
    static func allowed(permission: Bool, paused: Bool, secureInput: Bool, expected: CaptureForegroundIdentity?, current: CaptureForegroundIdentity?) -> Bool {
        permission && !paused && !secureInput && expected != nil && expected == current
    }
    static func invalidated(expected: CaptureForegroundIdentity?, activated: CaptureForegroundIdentity?) -> Bool {
        expected == nil || activated == nil || expected != activated
    }
}

enum CapturePhase: Equatable { case idle, selecting, capturing, editing, saving }

/// Authority for every asynchronous capture/export completion. An old image
/// cannot regain authority after cancel, topology change, pause or shutdown.
struct CaptureSession {
    private(set) var phase: CapturePhase = .idle
    private(set) var generation: UInt64 = 0

    mutating func begin(allowed: Bool) -> UInt64? {
        guard allowed, phase == .idle else { return nil }
        generation &+= 1
        phase = .selecting
        return generation
    }

    func isCurrent(_ ticket: UInt64, phase expected: CapturePhase) -> Bool {
        generation == ticket && phase == expected
    }

    mutating func advance(_ ticket: UInt64, from: CapturePhase, to: CapturePhase) -> Bool {
        guard isCurrent(ticket, phase: from) else { return false }
        phase = to
        return true
    }

    mutating func cancel() {
        generation &+= 1
        phase = .idle
    }
}

/// Shared explicit export boundary. The expensive encode runs only after an
/// authorized user action, and authorization is rechecked before the sink.
enum CaptureExport {
    enum Result: Equatable { case completed, unauthorized, failed }
    static func perform(authorized: () -> Bool, encode: () -> Data?,
                        sink: (Data) throws -> Bool) -> Result {
        guard authorized() else { return .unauthorized }
        guard let data = encode() else { return .failed }
        guard authorized() else { return .unauthorized }
        do { return try sink(data) ? .completed : .failed }
        catch { return .failed }
    }
}

/// Preserve the source's supported RGB profile for the owned crop,
/// annotated output and preview. Fall back to sRGB only when the source
/// profile is absent/non-RGB or Quartz cannot create an 8-bit context.
enum CaptureBitmap {
    static func context(width:Int,height:Int,source:CGImage)->CGContext? {
        let fallback=CGColorSpace(name:CGColorSpace.sRGB)!
        func make(_ colorSpace:CGColorSpace)->CGContext? {
            CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
                space:colorSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        if let profile=source.colorSpace,profile.model == .rgb,let context=make(profile) { return context }
        return make(fallback)
    }
}

/// Own an immutable, explicitly invoked single-display snapshot. Cropping
/// makes a new backing store so the unselected screen pixels are not retained
/// by CGImage's potentially shared cropping view.
struct FrozenCapture {
    let display: CaptureDisplay
    let image: CGImage
    func crop(_ region: CaptureRegion) -> CGImage? {
        let width = (display.frame.width * display.scale).rounded()
        let height = (display.frame.height * display.scale).rounded()
        guard region.display == display, width.isFinite, height.isFinite,
              width >= 1, height >= 1, width <= 16384, height <= 16384, width * height <= 32_000_000,
              image.width == Int(width), image.height == Int(height) else { return nil }
        let pixels = CGRect(x: (region.sourceRect.minX * display.scale).rounded(),
                            y: (region.sourceRect.minY * display.scale).rounded(),
                            width: CGFloat(region.pixelWidth), height: CGFloat(region.pixelHeight))
        guard CGRect(x: 0,y: 0,width: image.width,height: image.height).contains(pixels),
              let selection = image.cropping(to: pixels),
              let context = CaptureBitmap.context(width:region.pixelWidth,height:region.pixelHeight,source:image) else { return nil }
        context.interpolationQuality = .none
        context.draw(selection, in: CGRect(origin: .zero, size: CGSize(width: region.pixelWidth,height: region.pixelHeight)))
        return context.makeImage()
    }
}

/// Display-local, top-left keyboard selection geometry. Selection is never
/// confirmed by movement alone. The exact CaptureRegion pixel gate is shared
/// with mouse input, including inward rounding and bounds.
struct CaptureKeyboardSelection {
    enum Direction { case left, right, up, down }
    let display: CaptureDisplay
    private(set) var rect: CGRect

    init?(display: CaptureDisplay) {
        let size = display.frame.size
        guard size.width.isFinite, size.height.isFinite, size.width >= 3, size.height >= 3 else { return nil }
        let w = max(3, floor(size.width / 3)), h = max(3, floor(size.height / 3))
        self.display = display
        rect = CGRect(x: floor((size.width-w)/2), y: floor((size.height-h)/2), width: w, height: h)
        guard region != nil else { return nil }
    }

    init?(display: CaptureDisplay, rect: CGRect) {
        let clipped = rect.intersection(CGRect(origin: .zero, size: display.frame.size))
        guard CaptureRegion(display: display, from: clipped.origin,
                            to: CGPoint(x: clipped.maxX,y: clipped.maxY)) != nil else { return nil }
        self.display = display
        self.rect = clipped
    }

    var region: CaptureRegion? {
        CaptureRegion(display: display, from: rect.origin, to: CGPoint(x: rect.maxX, y: rect.maxY))
    }

    mutating func adjust(_ direction: Direction, resize: Bool, fine: Bool = false) {
        let step: CGFloat = fine ? 1 : 10
        let dx: CGFloat = direction == .left ? -step : direction == .right ? step : 0
        let dy: CGFloat = direction == .up ? -step : direction == .down ? step : 0
        let size = display.frame.size
        if resize {
            rect.size.width = min(size.width-rect.minX, max(3, rect.width+dx))
            rect.size.height = min(size.height-rect.minY, max(3, rect.height+dy))
        } else {
            rect.origin.x = min(size.width-rect.width, max(0, rect.minX+dx))
            rect.origin.y = min(size.height-rect.height, max(0, rect.minY+dy))
        }
    }
}

/// Pointer editing of one already-frozen display selection. Each gesture
/// starts from one immutable geometry so repeated drag events never drift.
struct CaptureSelectionDrag {
    enum Mode: Equatable {
        case replace, move, resize(horizontal: Int, vertical: Int)
    }
    let mode: Mode
    let origin: CGPoint
    let initial: CGRect?

    static func begin(at point: CGPoint, retained: CGRect?) -> Self {
        guard let r = retained else { return .init(mode: .replace, origin: point, initial: nil) }
        let hit: CGFloat = 7
        if r.insetBy(dx:-hit,dy:-hit).contains(point) {
            let left = abs(point.x-r.minX), right = abs(point.x-r.maxX)
            let top = abs(point.y-r.minY), bottom = abs(point.y-r.maxY)
            let x = min(left,right) <= hit ? (left <= right ? -1 : 1) : 0
            let y = min(top,bottom) <= hit ? (top <= bottom ? -1 : 1) : 0
            if x != 0 || y != 0 { return .init(mode: .resize(horizontal:x,vertical:y), origin:point, initial:r) }
            if r.contains(point) { return .init(mode:.move, origin:point, initial:r) }
        }
        return .init(mode:.replace, origin:point, initial:nil)
    }

    func selection(at point: CGPoint, display: CaptureDisplay) -> CaptureKeyboardSelection? {
        guard [origin.x,origin.y,point.x,point.y].allSatisfy(\.isFinite) else { return nil }
        let size = display.frame.size
        let dx = point.x-origin.x, dy = point.y-origin.y
        switch mode {
        case .replace:
            let rect = CGRect(x:min(origin.x,point.x),y:min(origin.y,point.y),
                              width:abs(dx),height:abs(dy))
            return .init(display:display,rect:rect)
        case .move:
            guard var r = initial else { return nil }
            r.origin.x = max(0,min(size.width-r.width,r.minX+dx))
            r.origin.y = max(0,min(size.height-r.height,r.minY+dy))
            return .init(display:display,rect:r)
        case .resize(let horizontal,let vertical):
            guard let r = initial else { return nil }
            var left=r.minX,right=r.maxX,top=r.minY,bottom=r.maxY
            if horizontal < 0 { left=max(0,min(right-3,left+dx)) }
            if horizontal > 0 { right=min(size.width,max(left+3,right+dx)) }
            if vertical < 0 { top=max(0,min(bottom-3,top+dy)) }
            if vertical > 0 { bottom=min(size.height,max(top+3,bottom+dy)) }
            return .init(display:display,rect:CGRect(x:left,y:top,width:right-left,height:bottom-top))
        }
    }
}

/// A visible frozen full-display selection must be discarded on deactivation.
/// Only a user-confirmed crop/editor is eligible for temporary suspension.
extension CapturePhase {
    var canSuspendEditor: Bool { self == .editing || self == .saving }
}

/// A cancelled/suspended save sheet can finish asynchronously after a later
/// sheet begins in the same capture generation. Give each sheet its own token.
struct CaptureSaveAttempt {
    private(set) var generation: UInt64 = 0
    mutating func begin() -> UInt64 { generation &+= 1; return generation }
    mutating func invalidate() { generation &+= 1 }
    func isCurrent(_ token: UInt64) -> Bool { generation == token }
}
