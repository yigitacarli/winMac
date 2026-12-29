// MIT License
// Copyright (c) 2019-2026 Ryan Hanson
// Based on Spectacle, Copyright (c) 2017 Eric Czarny
// Adapted from Rectangle WindowCalculation.swift and SnappingManager.swift.
// See NOTICE and LICENSES/Rectangle-MIT.txt.

import CoreGraphics

public enum SnapAction: Sendable, Equatable, CaseIterable {
    case leftHalf, rightHalf, maximize, restore
    case topLeftQuarter, topRightQuarter, bottomLeftQuarter, bottomRightQuarter
}

struct SnapScreen: Equatable {
    let id: CGDirectDisplayID
    let frame: CGRect
    let visibleFrame: CGRect
}

struct SnapPlan: Equatable {
    let action: SnapAction
    let screen: SnapScreen
    let rect: CGRect
}

public struct WindowCalculation {
    private static let floorTolerance: CGFloat = 0.0001

    /// Rectangle's fixed half split, with the trailing side taking any odd
    /// point remainder so the two halves cover the visible area.
    public static func calculateRect(for action: SnapAction, visibleFrame: CGRect, gaps: CGFloat = 0) -> CGRect? {
        guard valid(visibleFrame), action != .restore else { return nil }
        if action == .maximize { return visibleFrame }
        let safeGap = gaps.isFinite ? max(0, min(gaps, (min(visibleFrame.width, visibleFrame.height) - 2) / 3)) : 0
        let frame = visibleFrame.insetBy(dx: safeGap, dy: safeGap)
        let leftWidth = floor((frame.width - safeGap) * 0.5 + floorTolerance)
        let bottomHeight = floor((frame.height - safeGap) * 0.5 + floorTolerance)
        let rightWidth = frame.width - safeGap - leftWidth
        let topHeight = frame.height - safeGap - bottomHeight
        let rightX = frame.maxX - rightWidth
        let topY = frame.maxY - topHeight
        let rect: CGRect
        switch action {
        case .leftHalf: rect = .init(x: frame.minX, y: frame.minY, width: leftWidth, height: frame.height)
        case .rightHalf: rect = .init(x: rightX, y: frame.minY, width: rightWidth, height: frame.height)
        case .topLeftQuarter: rect = .init(x: frame.minX, y: topY, width: leftWidth, height: topHeight)
        case .topRightQuarter: rect = .init(x: rightX, y: topY, width: rightWidth, height: topHeight)
        case .bottomLeftQuarter: rect = .init(x: frame.minX, y: frame.minY, width: leftWidth, height: bottomHeight)
        case .bottomRightQuarter: rect = .init(x: rightX, y: frame.minY, width: rightWidth, height: bottomHeight)
        case .maximize, .restore: return nil
        }
        return valid(rect) ? rect : nil
    }

    /// Rectangle SnappingManager.directionalLocationOfCursor: inclusive
    /// screen bounds, corners before straight edges. Bottom-centre is omitted.
    static func dragAction(at point: CGPoint, frame: CGRect, margin: CGFloat = 5, cornerSize: CGFloat = 20) -> SnapAction? {
        guard valid(frame), point.x >= frame.minX, point.x <= frame.maxX,
              point.y >= frame.minY, point.y <= frame.maxY else { return nil }
        if point.x < frame.minX + margin + cornerSize {
            if point.y >= frame.maxY - margin - cornerSize { return .topLeftQuarter }
            if point.y <= frame.minY + margin + cornerSize { return .bottomLeftQuarter }
            if point.x < frame.minX + margin { return .leftHalf }
        }
        if point.x > frame.maxX - margin - cornerSize {
            if point.y >= frame.maxY - margin - cornerSize { return .topRightQuarter }
            if point.y <= frame.minY + margin + cornerSize { return .bottomRightQuarter }
            if point.x > frame.maxX - margin { return .rightHalf }
        }
        if point.y > frame.maxY - margin { return .maximize }
        return nil
    }

    static func dragPlan(at point: CGPoint, screens: [SnapScreen], gaps: CGFloat) -> SnapPlan? {
        for screen in screens {
            if let action = dragAction(at: point, frame: screen.frame),
               let rect = calculateRect(for: action, visibleFrame: screen.visibleFrame, gaps: gaps) {
                return .init(action: action, screen: screen, rect: rect)
            }
        }
        return nil
    }

    /// Proven native top-clamp behavior: a titled window may stop at the
    /// visible screen top while the pointer continues through the menu-bar
    /// inset to the physical snap edge. Keep this exception exact, local to
    /// maximize, and require measurable same-direction window movement.
    static func provesTopClampMotion(initial: CGRect, down: CGPoint, current: CGRect,
                                     pointer: CGPoint, screens: [SnapScreen]) -> Bool {
        guard valid(initial), valid(current), sameSize(initial.size,current.size),
              down.x.isFinite, down.y.isFinite, pointer.x.isFinite, pointer.y.isFinite,
              initial.contains(down), down.y >= initial.maxY - min(32,initial.height),
              let plan=dragPlan(at:pointer,screens:screens,gaps:0), plan.action == .maximize,
              let origin=screenContaining(initial,screens:screens), origin.id==plan.screen.id,
              let live=screenContaining(current,screens:screens), live.id==plan.screen.id
        else { return false }
        let cap=plan.screen.visibleFrame.maxY, headroom=cap-initial.maxY
        let dy=pointer.y-down.y, dx=pointer.x-down.x
        let wx=current.minX-initial.minX, wy=current.minY-initial.minY
        // The cap must actually explain the motion, not merely be nearby.
        // Stationary windows and unrelated horizontal translations fail.
        return dy>=15 && headroom>=1 && wy>=1 &&
            initial.maxY+dy>=cap && abs(current.maxY-cap)<=1 &&
            abs(wy-headroom)<=1 && abs(wx-dx)<=12
    }

    /// Rectangle ScreenDetection chooses the largest area intersection, not
    /// just the centre of a window straddling displays.
    static func screenContaining(_ window: CGRect, screens: [SnapScreen]) -> SnapScreen? {
        guard valid(window) else { return nil }
        var result: SnapScreen?
        var best: CGFloat = 0
        for screen in screens {
            let overlap = window.intersection(screen.frame)
            guard !overlap.isNull, !overlap.isEmpty else { continue }
            let area = overlap.width * overlap.height
            if area > best { best = area; result = screen }
        }
        return result
    }

    /// Rectangle SnappingManager.unsnapRestore keeps the current top edge,
    /// restores the remembered size and, if necessary, the right edge or
    /// cursor-centred x. Rectangle uses top-left Quartz coordinates; this
    /// adapter uses bottom-left Cocoa coordinates and retains the top.
    static func unsnapFrame(current: CGRect, original: CGRect, cursor: CGPoint) -> CGRect? {
        guard valid(current), valid(original), cursor.x.isFinite, cursor.y.isFinite,
              current.contains(cursor), !sameSize(current.size, original.size) else { return nil }
        var next = CGRect(x: current.minX, y: current.maxY - original.height,
                          width: original.width, height: original.height)
        if !next.contains(cursor) {
            next.origin.x = current.maxX - next.width
            if !next.contains(cursor) { next.origin.x = cursor.x - next.width / 2 }
        }
        // Refuse if vertical cursor geometry can't be retained (e.g. an
        // external resize/content drag), or if any coordinate is invalid.
        return valid(next) && next.contains(cursor) ? next : nil
    }

    static func sameSize(_ lhs: CGSize, _ rhs: CGSize) -> Bool {
        abs(lhs.width - rhs.width) <= 1 && abs(lhs.height - rhs.height) <= 1
    }

    /// Refuse a restore if a removed/repositioned display leaves only a tiny
    /// sliver accessible. Require meaningful overlap and a reachable title bar.
    static func canRestore(_ rect: CGRect, on screens: [SnapScreen]) -> Bool {
        guard valid(rect) else { return false }
        let titleHeight = min(rect.height, 32)
        let title = CGRect(x: rect.minX, y: rect.maxY - titleHeight, width: rect.width, height: titleHeight)
        for screen in screens where valid(screen.visibleFrame) {
            let visible = screen.visibleFrame.intersection(rect)
            let titleVisible = screen.visibleFrame.intersection(title)
            guard !visible.isNull, !titleVisible.isNull else { continue }
            let area = min(rect.width * rect.height, screen.visibleFrame.width * screen.visibleFrame.height)
            if visible.width * visible.height >= area * 0.25,
               titleVisible.width >= min(80, rect.width),
               titleVisible.height >= min(16, titleHeight) { return true }
        }
        return false
    }

    /// Rectangle CGExtension.screenFlipped; also works for negative origins.
    static func flipped(_ point: CGPoint, primaryMaxY: CGFloat) -> CGPoint {
        .init(x: point.x, y: primaryMaxY - point.y)
    }

    static func flipped(_ rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        guard !rect.isNull else { return rect }
        return .init(x: rect.origin.x, y: primaryMaxY - rect.maxY, width: rect.width, height: rect.height)
    }

    static func valid(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && rect.origin.x.isFinite && rect.origin.y.isFinite &&
        rect.width.isFinite && rect.height.isFinite && rect.width > 0 && rect.height > 0
    }

    static func matches(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 1 && abs(lhs.minY - rhs.minY) <= 1 &&
        abs(lhs.width - rhs.width) <= 1 && abs(lhs.height - rhs.height) <= 1
    }
}
