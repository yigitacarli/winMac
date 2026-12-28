import SwiftUI

/// Standalone, original path-only family. All shapes share a 24×24 design grid,
/// stroke 1.80 pt at design size (1.5 pt for small actions), rounded
/// caps/joins. No filled badges or raster assets.
enum WinMacGlyph: String, CaseIterable {
    case mouse, snap, autoQuit, keyboard, screen, general, pause, resume, quit
    case pen, rectangle, arrow, highlight, text, undo, clear, plus, minus, check, shield, chevron, lock, warning, app

    var path24: Path {
        var p = Path()
        func move(_ x:CGFloat,_ y:CGFloat) { p.move(to:CGPoint(x:x,y:y)) }
        func line(_ x:CGFloat,_ y:CGFloat) { p.addLine(to:CGPoint(x:x,y:y)) }
        func segment(_ a:CGFloat,_ b:CGFloat,_ c:CGFloat,_ d:CGFloat) {move(a,b);line(c,d)}
        func rounded(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat) {
            p.addRoundedRect(in:CGRect(x:x,y:y,width:w,height:h),cornerSize:CGSize(width:r,height:r))
        }
        func circle(_ x:CGFloat,_ y:CGFloat,_ radius:CGFloat) {
            p.addEllipse(in:CGRect(x:x-radius,y:y-radius,width:radius*2,height:radius*2))
        }
        switch self {
        case .mouse:
            // Broad rounded profile; split and wheel line are centered.
            rounded(4.5,2.4,15,20.0,7.1)
            segment(4.9,9.9,19.1,9.9);segment(12,2.8,12,9.9)
        case .snap:
            // Window family: matching outer geometry.
            rounded(2.35,4.0,19.3,16,2.6)
            segment(12,4.4,12,19.6)
        case .autoQuit:
            // Same window; cross wholly inside, not a competing filled badge.
            rounded(2.35,4.0,19.3,16,2.6)
            segment(9.2,9.2,14.8,14.8);segment(14.8,9.2,9.2,14.8)
        case .keyboard:
            rounded(2.35,4.6,19.3,14.8,2.6)
            // Short keys instead of a dense matrix. All rounded stroke marks.
            for y in [CGFloat(8.8),12.1] {
                for x in [CGFloat(7),12,17] {segment(x-0.4,y,x+0.4,y)}
            }
            segment(8.2,15.5,15.8,15.5)
        case .screen:
            // Equal corners, each with the same curve and length, central crop.
            move(8.8,2.7);line(5.5,2.7)
            p.addQuadCurve(to:CGPoint(x:2.7,y:5.5),control:CGPoint(x:2.7,y:2.7));line(2.7,8.8)
            move(15.2,2.7);line(18.5,2.7)
            p.addQuadCurve(to:CGPoint(x:21.3,y:5.5),control:CGPoint(x:21.3,y:2.7));line(21.3,8.8)
            move(21.3,15.2);line(21.3,18.5)
            p.addQuadCurve(to:CGPoint(x:18.5,y:21.3),control:CGPoint(x:21.3,y:21.3));line(15.2,21.3)
            move(8.8,21.3);line(5.5,21.3)
            p.addQuadCurve(to:CGPoint(x:2.7,y:18.5),control:CGPoint(x:2.7,y:21.3));line(2.7,15.2)
            rounded(8.7,8.7,6.6,6.6,1.0)
        case .general:
            // Six mechanically balanced lobes rather than crowded toothed
            // outline; a round central hub keeps Settings immediately legible.
            let lobes = 6
            for i in 0..<lobes {
                let base = -Double.pi/2 + Double(i)*2*Double.pi/Double(lobes)
                let profile:[(Double,CGFloat)] = [(-29,7.5),(-20,7.5),(-13,9.1),(13,9.1),(20,7.5),(29,7.5)]
                for (j,v) in profile.enumerated() {
                    let a=base+v.0*Double.pi/180
                    let x=12+CGFloat(cos(a))*v.1, y=12+CGFloat(sin(a))*v.1
                    if i==0 && j==0 {move(x,y)} else {line(x,y)}
                }
            }
            p.closeSubpath()
            circle(12,12,2.75)
        case .pause:
            circle(12,12,9.2);segment(9.3,8.3,9.3,15.7);segment(14.7,8.3,14.7,15.7)
        case .resume:
            circle(12,12,9.2);move(10.0,8.4);line(15.5,12);line(10.0,15.6);p.closeSubpath()
        case .quit:
            // Same circular optical footprint, power stem at top.
            p.addArc(center:CGPoint(x:12,y:12),radius:9.2,startAngle:.degrees(-67),endAngle:.degrees(247),clockwise:false)
            segment(12,2.8,12,11.7)
        case .pen:
            move(4,16.5);line(15.3,5.2)
            p.addQuadCurve(to:CGPoint(x:18,y:3.8),control:CGPoint(x:16.6,y:3.7))
            line(20.2,6);p.addQuadCurve(to:CGPoint(x:18.8,y:8.7),control:CGPoint(x:20.4,y:7.4))
            line(7.5,20);line(3.5,20.5);line(4,16.5);segment(13.8,6.8,17.2,10.2)
        case .rectangle:
            rounded(3.5,5.5,17,13,2)
        case .arrow:
            segment(4,20,20,4);move(9,4);line(20,4);line(20,15)
        case .highlight:
            move(4.8,12.2);line(14.5,3.8)
            p.addQuadCurve(to:CGPoint(x:17.4,y:3.7),control:CGPoint(x:16,y:2.5))
            line(20.4,7);p.addQuadCurve(to:CGPoint(x:20.3,y:9.9),control:CGPoint(x:21.7,y:8.4))
            line(10.6,18.3);line(4.8,12.2)
            move(4.8,12.2);line(4.2,17);line(7.5,20.3);line(10.6,18.3)
            segment(3,21,15.5,21)
        case .text:
            move(2.8,18);line(7.4,6);line(12.1,18);segment(4.6,13.6,10.3,13.6)
            move(14.6,11.1);p.addQuadCurve(to:CGPoint(x:18.5,y:9.6),control:CGPoint(x:16,y:9.5))
            p.addQuadCurve(to:CGPoint(x:21.2,y:12.2),control:CGPoint(x:21.2,y:9.6));line(21.2,18)
            move(21.2,13.5);line(17.8,13.5);p.addQuadCurve(to:CGPoint(x:14.5,y:16),control:CGPoint(x:14.5,y:13.5))
            p.addQuadCurve(to:CGPoint(x:17.3,y:18.2),control:CGPoint(x:14.5,y:18.2))
            p.addQuadCurve(to:CGPoint(x:21.2,y:16.5),control:CGPoint(x:19.9,y:18.2))
        case .undo:
            move(10.5,4);line(4.5,10);line(10.5,16);move(4.5,10);line(15.3,10)
            p.addCurve(to:CGPoint(x:15.3,y:20),control1:CGPoint(x:23,y:10),control2:CGPoint(x:23,y:20))
            line(12.5,20)
        case .clear:
            circle(12,12,8.5);segment(9,9,15,15);segment(15,9,9,15)
        case .plus:
            segment(12,4,12,20);segment(4,12,20,12)
        case .minus:
            // Same bare geometry and optical width as the adjacent plus.
            segment(4,12,20,12)
        case .check:
            move(4,12);line(9,17);line(20,6)
        case .shield:
            move(12,3.5);line(19.5,6.5);line(19.5,12.5)
            p.addQuadCurve(to:CGPoint(x:12,y:20.5),control:CGPoint(x:18,y:18))
            p.addQuadCurve(to:CGPoint(x:4.5,y:12.5),control:CGPoint(x:6,y:18))
            line(4.5,6.5);line(12,3.5);p.closeSubpath()
            move(8.4,12);line(11,14.6);line(15.8,9.5)
        case .chevron:
            move(6,9);line(12,15);line(18,9)
        case .lock:
            rounded(5,10.5,14,10.5,2.3)
            move(8,10.5);line(8,7.1)
            p.addQuadCurve(to:CGPoint(x:12,y:3.1),control:CGPoint(x:8,y:3.1))
            p.addQuadCurve(to:CGPoint(x:16,y:7.1),control:CGPoint(x:16,y:3.1));line(16,10.5)
            segment(12,14.8,12,17)
        case .warning:
            move(10.3,4.3);p.addQuadCurve(to:CGPoint(x:13.7,y:4.3),control:CGPoint(x:12,y:1.7))
            line(21,17.4);p.addQuadCurve(to:CGPoint(x:19.3,y:20.1),control:CGPoint(x:22.5,y:20.1))
            line(4.7,20.1);p.addQuadCurve(to:CGPoint(x:3,y:17.4),control:CGPoint(x:1.5,y:20.1))
            line(10.3,4.3);p.closeSubpath();segment(12,8,12,13.2);segment(12,16.8,12,17.1)
        case .app:
            rounded(2.35,4,19.3,16,2.6);segment(2.8,8.5,21.2,8.5)

        }
        return p
    }

    func path(in rect:CGRect) -> Path {
        let s=min(rect.width,rect.height)/24
        let x=rect.midX-12*s,y=rect.midY-12*s
        return path24.applying(CGAffineTransform(scaleX:s,y:s)).applying(CGAffineTransform(translationX:x,y:y))
    }
}

struct WinMacGlyphView: View {
    let glyph:WinMacGlyph
    let size:CGFloat
    init(_ glyph:WinMacGlyph,size:CGFloat=24) { self.glyph=glyph;self.size=size }
    static func strokeWidth(for size:CGFloat)->CGFloat { size < 20 ? 1.5 : 1.8*size/24 }
    var body:some View {
        glyph.path(in:CGRect(x:0,y:0,width:size,height:size))
            .stroke(style:StrokeStyle(lineWidth:Self.strokeWidth(for:size),lineCap:.round,lineJoin:.round))
            .frame(width:size,height:size)
            .accessibilityHidden(true)
    }
}
