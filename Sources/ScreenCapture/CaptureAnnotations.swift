import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// All stroke points are image-normalized, top-left orientation. Rendering and
// export share exactly the same renderer, independent of editor preview size.
enum CaptureTool: String, CaseIterable, Identifiable, Sendable {
    case pen, rectangle, arrow, highlight, text
    var id: Self { self }
    var title: String {
        switch self {
        case .pen: L10n.text("Kalem")
        case .rectangle: L10n.text("Dikdörtgen")
        case .arrow: L10n.text("Ok")
        case .highlight: L10n.text("Vurgula")
        case .text: L10n.text("Metin")
        }
    }
    var glyph: WinMacGlyph {
        switch self {
        case .pen: .pen
        case .rectangle: .rectangle
        case .arrow: .arrow
        case .highlight: .highlight
        case .text: .text
        }
    }
}

enum CaptureColor: String, CaseIterable, Identifiable, Sendable {
    case red, yellow, green, blue, white, black
    var id: Self { self }
    var title: String {
        switch self {
        case .red: L10n.text("Kırmızı")
        case .yellow: L10n.text("Sarı")
        case .green: L10n.text("Yeşil")
        case .blue: L10n.text("Mavi")
        case .white: L10n.text("Beyaz")
        case .black: L10n.text("Siyah")
        }
    }
    func cgColor(alpha: CGFloat = 1) -> CGColor {
        let rgb: (CGFloat,CGFloat,CGFloat)
        switch self {
        case .red: rgb = (0.87,0.12,0.16)
        case .yellow: rgb = (1,0.83,0.05)
        case .green: rgb = (0.12,0.72,0.29)
        case .blue: rgb = (0.10,0.42,0.95)
        case .white: rgb = (1,1,1)
        case .black: rgb = (0,0,0)
        }
        return CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: alpha)
    }
}

struct CaptureStroke: Equatable {
    let tool: CaptureTool
    var points: [CGPoint]
    var color: CaptureColor? = nil
    var text: String? = nil

    static func normalized(_ point: CGPoint, in size: CGSize) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(x: min(1, max(0, point.x / size.width)),
                       y: min(1, max(0, point.y / size.height)))
    }

    mutating func append(_ point: CGPoint) {
        if tool == .pen || tool == .highlight {
            // Bound stroke memory in unusually long gestures.
            if points.count < 8192, points.last != point { points.append(point) }
        } else if points.count < 2 { points.append(point) }
        else { points[1] = point }
    }
}

struct CaptureAnnotations {
    private(set) var strokes: [CaptureStroke] = []
    mutating func add(_ stroke: CaptureStroke) {
        guard strokes.count < 256 else { return }
        if stroke.tool == .text {
            guard let text = stroke.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                  stroke.points.count == 1 else { return }
            var valid = stroke
            valid.text = String(text.prefix(160)).replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            strokes.append(valid)
        } else if stroke.points.count >= 2 ||
                    ((stroke.tool == .pen || stroke.tool == .highlight) && stroke.points.count == 1) {
            strokes.append(stroke)
        }
    }
    mutating func undo() { if !strokes.isEmpty { strokes.removeLast() } }

    static func draw(_ strokes: [CaptureStroke], in context: CGContext, size: CGSize, referencePixelSize: CGSize? = nil) {
        context.saveGState()
        context.clip(to: CGRect(origin: .zero, size: size))
        let reference = referencePixelSize ?? size
        let factor = min(size.width / reference.width, size.height / reference.height)
        let line = max(2, min(reference.width, reference.height) * 0.007) * factor
        for stroke in strokes {
            let points = stroke.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            guard let first = points.first else { continue }
            let color = stroke.color ?? (stroke.tool == .highlight ? .yellow : .red)
            if stroke.tool == .text {
                guard let text = stroke.text, !text.isEmpty else { continue }
                let fontSize = max(12, min(reference.width, reference.height) * 0.045) * factor
                guard let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil) else { continue }
                let value = NSAttributedString(string: text, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor()
                ])
                context.saveGState()
                context.translateBy(x: first.x, y: first.y + fontSize)
                context.scaleBy(x: 1, y: -1)
                context.textMatrix = .identity
                context.textPosition = .zero
                CTLineDraw(CTLineCreateWithAttributedString(value), context)
                context.restoreGState()
                continue
            }
            if points.count == 1 && (stroke.tool == .pen || stroke.tool == .highlight) {
                let diameter=stroke.tool == .highlight ? line*5:line
                context.setFillColor(color.cgColor(alpha:stroke.tool == .highlight ? 0.48:1))
                context.fillEllipse(in:CGRect(x:first.x-diameter/2,y:first.y-diameter/2,width:diameter,height:diameter))
                continue
            }
            guard let last = points.last, points.count >= 2 else { continue }
            context.setStrokeColor(color.cgColor())
            context.setLineWidth(line)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            switch stroke.tool {
            case .pen, .highlight:
                if stroke.tool == .highlight {
                    context.setStrokeColor(color.cgColor(alpha: 0.48))
                    context.setLineWidth(line * 5)
                }
                context.beginPath()
                context.addLines(between: points)
                context.strokePath()
            case .rectangle:
                context.stroke(CGRect(x: min(first.x,last.x), y: min(first.y,last.y),
                                      width: abs(first.x-last.x), height: abs(first.y-last.y)))
            case .text: break
            case .arrow:
                let theta = atan2(last.y - first.y, last.x - first.x)
                let len = min(hypot(last.x-first.x, last.y-first.y) * 0.45, line * 5)
                context.move(to: first)
                context.addLine(to: last)
                context.move(to: CGPoint(x: last.x-len*cos(theta-0.55), y: last.y-len*sin(theta-0.55)))
                context.addLine(to: last)
                context.addLine(to: CGPoint(x: last.x-len*cos(theta+0.55), y: last.y-len*sin(theta+0.55)))
                context.strokePath()
            }
        }
        context.restoreGState()
    }

    func render(base: CGImage) -> CGImage? {
        guard !strokes.isEmpty else { return base }
        let size = CGSize(width: base.width, height: base.height)
        guard let context=CaptureBitmap.context(width:base.width,height:base.height,source:base) else { return nil }
        context.draw(base, in: CGRect(origin: .zero, size: size))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        Self.draw(strokes, in: context, size: size)
        return context.makeImage()
    }

    func png(base: CGImage) -> Data? {
        guard let image = render(base: base) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
