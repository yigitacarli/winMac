import XCTest
import AppKit
import ImageIO
@testable import WinMac

final class CaptureFileAcceptanceTests: XCTestCase {
    @MainActor func testSelectedRegionAnnotationAtomicPNGSaveAndDeniedExport() throws {
        // Only generated fixture pixels and a private temporary directory.
        // No SCK invocation, user desktop, save panel, or general pasteboard.
        let source = try ScreenCaptureTests.syntheticImage(width: 240, height: 150)
        let display = CaptureDisplay(id: 17, frame: CGRect(x: -120, y: -75, width: 120, height: 75), scale: 2)
        let region = try XCTUnwrap(CaptureRegion(display: display, from: CGPoint(x: 10, y: 5), to: CGPoint(x: 90, y: 30)))
        let crop = try XCTUnwrap(FrozenCapture(display: display, image: source).crop(region))
        let document = CaptureDocument(image: crop)
        document.color = .red
        document.select(.rectangle)
        document.preview = CaptureStroke(tool: .rectangle, points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.8, y: 0.8)], color: .red)
        document.commit()

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WinMacFileAcceptance-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("selection.png")

        var authorized = false
        var writes = 0
        let result = CaptureExport.perform(authorized: { authorized }, encode: { document.png() }, sink: { data in
            try data.write(to: path, options: .atomic)
            writes += 1
            return true
        })
        XCTAssertEqual(result, .unauthorized)
        XCTAssertEqual(writes, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))

        authorized = true
        XCTAssertEqual(CaptureExport.perform(authorized: { authorized }, encode: { document.png() }, sink: { data in
            try data.write(to: path, options: .atomic)
            writes += 1
            return true
        }), .completed)
        XCTAssertEqual(writes, 1)
        let saved = try XCTUnwrap(CGImageSourceCreateWithURL(path as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(saved), 1)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(saved, 0, nil))
        XCTAssertEqual(image.width, region.pixelWidth)
        XCTAssertEqual(image.height, region.pixelHeight)
        XCTAssertEqual(image.width, 160)
        XCTAssertEqual(image.height, 50)
        XCTAssertNotEqual(image.width, source.width)
        let exportedData = try Data(contentsOf: path)
        XCTAssertEqual(exportedData, document.png())
        XCTAssertNotEqual(exportedData, CaptureAnnotations().png(base: crop))
        // After cancellation, an existing chosen file must not be rewritten.
        authorized = false
        document.undo()
        XCTAssertEqual(CaptureExport.perform(authorized: { authorized }, encode: { document.png() }, sink: { _ in
            XCTFail("Cancelled export wrote bytes"); return false
        }), .unauthorized)
        XCTAssertEqual(try Data(contentsOf: path), exportedData)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["selection.png"])
    }
}
