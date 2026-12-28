import AppKit
import SwiftUI
import XCTest
@testable import WinMac

final class WinMacGlyphTests: XCTestCase {
    // Actual rasterization of the exact same path and stroke as the production
    // native SwiftUI view; no screenshot or private screen data involved.
    @MainActor func testOneOriginalFamilyRailOpticalMassAndCenters() throws {
        XCTAssertEqual(Set(PanelTab.allCases.map(\.glyph)).count,6)
        XCTAssertEqual(WinMacGlyphView.strokeWidth(for:26),1.95,accuracy:0.0001)
        XCTAssertEqual(WinMacGlyphView.strokeWidth(for:17),1.5,accuracy:0.0001)
        for scale in [1,2] {
            var weights=[Double]()
            for tab in PanelTab.allCases {
                let measured=try measure(tab.glyph,size:26,slot:CGSize(width:34,height:28),scale:scale)
                weights.append(measured.mass)
                XCTAssertEqual(measured.x,17,accuracy:0.6,tab.rawValue)
                XCTAssertEqual(measured.y,14,accuracy:0.85,tab.rawValue)
                XCTAssertGreaterThan(measured.mass,100,tab.rawValue)
                print("D2 glyph \(tab.rawValue) \(scale)x mass=\(measured.mass) centroid=(\(measured.x),\(measured.y))")
            }
            let ratio=try XCTUnwrap(weights.max()) / XCTUnwrap(weights.min())
            XCTAssertLessThanOrEqual(ratio,1.20)
            print("D2 actual rail mass ratio \(scale)x=\(ratio)")
            for glyph in WinMacGlyph.allCases where !PanelTab.allCases.map(\.glyph).contains(glyph) {
                let measured=try measure(glyph,size:22,slot:CGSize(width:28,height:28),scale:scale)
                XCTAssertGreaterThan(measured.mass,2,glyph.rawValue)
            }
        }
    }

    @MainActor private func measure(_ glyph:WinMacGlyph,size:CGFloat,slot:CGSize,scale:Int) throws -> (mass:Double,x:Double,y:Double) {
        let w=Int(slot.width)*scale,h=Int(slot.height)*scale
        let ctx=try XCTUnwrap(CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x:0,y:CGFloat(h));ctx.scaleBy(x:CGFloat(scale),y:-CGFloat(scale))
        let rect=CGRect(x:(slot.width-size)/2,y:(slot.height-size)/2,width:size,height:size)
        ctx.addPath(glyph.path(in:rect).cgPath)
        ctx.setStrokeColor(NSColor.black.cgColor);ctx.setLineWidth(WinMacGlyphView.strokeWidth(for:size))
        ctx.setLineCap(.round);ctx.setLineJoin(.round);ctx.strokePath()
        let image=try XCTUnwrap(ctx.makeImage()),rep=NSBitmapImageRep(cgImage:image)
        var mass=0.0,xsum=0.0,ysum=0.0
        for y in 0..<h { for x in 0..<w {
            let alpha=Double(rep.colorAt(x:x,y:y)?.alphaComponent ?? 0)
            if (x==0 || y==0 || x==w-1 || y==h-1) { XCTAssertLessThan(alpha,0.05,glyph.rawValue) }
            mass+=alpha;xsum+=alpha*(Double(x)+0.5);ysum+=alpha*(Double(y)+0.5)
        }}
        XCTAssertGreaterThan(mass,0)
        return (mass/Double(scale*scale),xsum/mass/Double(scale),ysum/mass/Double(scale))
    }
}
