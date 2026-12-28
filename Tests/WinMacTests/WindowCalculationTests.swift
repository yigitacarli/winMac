// Rectangle source geometry fixture (MIT, Copyright (c) 2019-2026 Ryan Hanson).
import CoreGraphics
import XCTest
@testable import WinMac

final class WindowCalculationTests: XCTestCase {
    func testHalfWindowsWithoutGaps() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1200, height: 800)

        XCTAssertEqual(
            WindowCalculation.calculateRect(for: .leftHalf, visibleFrame: visibleFrame, gaps: 0),
            CGRect(x: 0, y: 0, width: 600, height: 800)
        )
        XCTAssertEqual(
            WindowCalculation.calculateRect(for: .rightHalf, visibleFrame: visibleFrame, gaps: 0),
            CGRect(x: 600, y: 0, width: 600, height: 800)
        )
    }

    func testMaximizeUsesEntireVisibleFrameEvenWithLegacyGaps() {
        let visible = CGRect(x: -1200, y: 40, width: 1200, height: 800)
        XCTAssertEqual(WindowCalculation.calculateRect(for: .maximize, visibleFrame: visible, gaps: 7), visible)
    }

    func testQuartersAndDockVisibleFrame() {
        let visible = CGRect(x: -1200, y: 40, width: 1200, height: 800)
        XCTAssertEqual(WindowCalculation.calculateRect(for: .topLeftQuarter, visibleFrame: visible), .init(x: -1200, y: 440, width: 600, height: 400))
        XCTAssertEqual(WindowCalculation.calculateRect(for: .topRightQuarter, visibleFrame: visible), .init(x: -600, y: 440, width: 600, height: 400))
        XCTAssertEqual(WindowCalculation.calculateRect(for: .bottomLeftQuarter, visibleFrame: visible), .init(x: -1200, y: 40, width: 600, height: 400))
        XCTAssertEqual(WindowCalculation.calculateRect(for: .bottomRightQuarter, visibleFrame: visible), .init(x: -600, y: 40, width: 600, height: 400))
        XCTAssertNil(WindowCalculation.calculateRect(for: .restore, visibleFrame: visible))
    }

    func testAllEdgeAndCornerAreasAreExclusiveAndBottomCenterDoesNothing() throws {
        let screen = SnapScreen(id: 9, frame: .init(x: -1200, y: -100, width: 1200, height: 860),
                                visibleFrame: .init(x: -1200, y: -60, width: 1200, height: 800))
        let cases: [(CGPoint, SnapAction)] = [
            (.init(x: -1200, y: 760), .topLeftQuarter), (.init(x: 0, y: 760), .topRightQuarter),
            (.init(x: -1200, y: -100), .bottomLeftQuarter), (.init(x: 0, y: -100), .bottomRightQuarter),
            (.init(x: -1199, y: 400), .leftHalf), (.init(x: -1, y: 400), .rightHalf),
            (.init(x: -600, y: 760), .maximize)
        ]
        for (point, action) in cases {
            let plan = try XCTUnwrap(WindowCalculation.dragPlan(at: point, screens: [screen], gaps: 0))
            XCTAssertEqual(plan.action, action)
            XCTAssertEqual(plan.screen, screen)
            XCTAssertEqual(plan.rect, WindowCalculation.calculateRect(for: action, visibleFrame: screen.visibleFrame))
        }
        for point in [CGPoint(x: -600, y: -100), .init(x: -600, y: 400), .init(x: -1201, y: 760), .init(x: 1, y: 760)] {
            XCTAssertNil(WindowCalculation.dragPlan(at: point, screens: [screen], gaps: 0))
        }
    }

    func testOddDimensionsAndLegacyGapsPartitionWithoutUnexpectedSpace() throws {
        let frame = CGRect(x: -1201, y: -10, width: 1201, height: 801)
        let left = try XCTUnwrap(WindowCalculation.calculateRect(for: .leftHalf, visibleFrame: frame))
        let right = try XCTUnwrap(WindowCalculation.calculateRect(for: .rightHalf, visibleFrame: frame))
        XCTAssertEqual(left.width, 600)
        XCTAssertEqual(right.width, 601)
        XCTAssertEqual(left.maxX, right.minX)
        XCTAssertEqual(left.union(right), frame)
        let gappedLeft = try XCTUnwrap(WindowCalculation.calculateRect(for: .leftHalf, visibleFrame: frame, gaps: 7))
        let gappedRight = try XCTUnwrap(WindowCalculation.calculateRect(for: .rightHalf, visibleFrame: frame, gaps: 7))
        XCTAssertEqual(gappedRight.minX - gappedLeft.maxX, 7)
        XCTAssertEqual(gappedLeft.minX, frame.minX + 7)
        XCTAssertEqual(gappedRight.maxX, frame.maxX - 7)
        XCTAssertNil(WindowCalculation.calculateRect(for: .leftHalf, visibleFrame: .null))
    }

    func testLargestScreenIntersectionAndFlippedCoordinatesAreStable() {
        let primary = SnapScreen(id: 1, frame: .init(x: 0, y: 0, width: 1200, height: 860), visibleFrame: .init(x: 0, y: 40, width: 1200, height: 800))
        let secondary = SnapScreen(id: 2, frame: .init(x: -1200, y: -100, width: 1200, height: 860), visibleFrame: .init(x: -1200, y: -60, width: 1200, height: 800))
        let window = CGRect(x: -300, y: 120, width: 400, height: 300)
        XCTAssertEqual(WindowCalculation.screenContaining(window, screens: [primary, secondary]), secondary)
        let flipped = WindowCalculation.flipped(secondary.visibleFrame, primaryMaxY: 860)
        XCTAssertEqual(flipped, .init(x: -1200, y: 120, width: 1200, height: 800))
        XCTAssertEqual(WindowCalculation.flipped(flipped, primaryMaxY: 860), secondary.visibleFrame)
        XCTAssertNil(WindowCalculation.screenContaining(.init(x: 3000, y: 3000, width: 10, height: 10), screens: [primary, secondary]))
    }

    func testCapturedQuartzEventCoordinateConversionAndRestoreVisibility() {
        let point = CGPoint(x: -1199, y: 960)
        let captured = EventTapManager.snapPoint(fromQuartz: point, primaryMaxY: 860)
        XCTAssertEqual(captured, .init(x: -1199, y: -100))
        XCTAssertEqual(WindowCalculation.flipped(WindowCalculation.flipped(point, primaryMaxY: 860), primaryMaxY: 860), point)
        let primary = SnapScreen(id: 1, frame: .init(x: 0, y: 0, width: 1200, height: 860), visibleFrame: .init(x: 0, y: 40, width: 1200, height: 800))
        XCTAssertFalse(WindowCalculation.canRestore(.init(x: -399, y: 120, width: 400, height: 300), on: [primary]))
        XCTAssertFalse(WindowCalculation.canRestore(.init(x: 100, y: 700, width: 400, height: 300), on: [primary])) // unreachable title bar
        XCTAssertTrue(WindowCalculation.canRestore(.init(x: -50, y: 120, width: 400, height: 300), on: [primary]))
    }
    func testUnsnapFrameMatchesRectangleQuartzReferenceAcrossOrigins() throws {
        // This is the exact upstream unsnapRestore geometry block, isolated
        // from AccessibilityElement writes. It uses top-left Quartz frames.
        func rectangleReference(_ currentRect: CGRect, restoreRect: CGRect, cursorLoc: CGPoint) -> CGRect {
            var newRect = currentRect
            newRect.size = restoreRect.size
            if !newRect.contains(cursorLoc) {
                newRect.origin = CGPoint(x: currentRect.maxX - newRect.width, y: newRect.minY)
                if !newRect.contains(cursorLoc) {
                    newRect.origin = CGPoint(x: cursorLoc.x - (newRect.width / 2), y: newRect.minY)
                }
            }
            return newRect
        }
        for origin in [CGPoint(x: 0, y: 0), CGPoint(x: -1200, y: -100)] {
            let current = CGRect(origin: origin, size: CGSize(width: 1000, height: 700))
            let original = CGRect(x: origin.x + 100, y: origin.y + 100, width: 400, height: 300)
            for offset in [50.0, 550, 950] {
                let pointer = CGPoint(x: origin.x + offset, y: current.maxY - 20)
                let quartz = rectangleReference(
                    WindowCalculation.flipped(current, primaryMaxY: 860),
                    restoreRect: WindowCalculation.flipped(original, primaryMaxY: 860),
                    cursorLoc: WindowCalculation.flipped(pointer, primaryMaxY: 860))
                let expected = WindowCalculation.flipped(quartz, primaryMaxY: 860)
                XCTAssertEqual(WindowCalculation.unsnapFrame(current: current, original: original, cursor: pointer),
                               expected)
            }
        }
        let window = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let original = CGRect(x: 100, y: 100, width: 400, height: 300)
        XCTAssertNil(WindowCalculation.unsnapFrame(current: window, original: original, cursor: CGPoint(x: 500, y: 100)))
        XCTAssertNil(WindowCalculation.unsnapFrame(current: window, original: original, cursor: CGPoint(x: 1500, y: 690)))
    }

}
