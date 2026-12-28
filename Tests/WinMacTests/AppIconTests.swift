import AppKit
import XCTest
@testable import WinMac

final class AppIconTests: XCTestCase {
    @MainActor func testNativeAkisTemplateHasCenteredTransparentVisibleMark() throws {
        let icon = AppDelegate.menuBarIcon()
        XCTAssertTrue(icon.isTemplate)
        XCTAssertEqual(icon.size, NSSize(width:18,height:18))
        for scale in [1,2] {
            let side=18*scale
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:side,pixelsHigh:side,
                bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
            bitmap.size=icon.size
            let context=try XCTUnwrap(NSGraphicsContext(bitmapImageRep:bitmap))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current=context
            icon.draw(in:NSRect(origin:.zero,size:icon.size),from:.zero,operation:.sourceOver,fraction:1)
            NSGraphicsContext.restoreGraphicsState()
            var xs=[Int](), ys=[Int]()
            for y in 0..<side { for x in 0..<side {
                if let c=bitmap.colorAt(x:x,y:y), c.alphaComponent>0.3 { xs.append(x); ys.append(y) }
            }}
            XCTAssertGreaterThan(xs.count, 10)
            let minX=try XCTUnwrap(xs.min()), maxX=try XCTUnwrap(xs.max())
            let minY=try XCTUnwrap(ys.min()), maxY=try XCTUnwrap(ys.max())
            XCTAssertGreaterThan(minX,0); XCTAssertLessThan(maxX,side-1)
            XCTAssertGreaterThan(minY,0); XCTAssertLessThan(maxY,side-1)
            XCTAssertEqual(Double(minX+maxX)/2, Double(side-1)/2, accuracy:Double(scale)*1.0)
            XCTAssertEqual(Double(minY+maxY)/2, Double(side-1)/2, accuracy:Double(scale)*1.0)
            if let path=ProcessInfo.processInfo.environment["WINMAC_PANEL_SNAPSHOTS"] {
                try XCTUnwrap(bitmap.representation(using:.png,properties:[:])).write(to:
                    URL(fileURLWithPath:path).appendingPathComponent("Akis-native-template-\(scale)x.png"))
            }
        }
    }
}
