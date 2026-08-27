//
//  NvimMate
//  NvimMateListViewport.swift
//
//  Shared bounded viewport math for native completion and signature lists.
//

import Cocoa

final class NvimMateListScroller: NSScroller {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard !isHidden, knobProportion < 1 else { return }

        let slot = bounds.insetBy(dx: 2, dy: 2)
        guard slot.height > 0 else { return }
        let knobHeight = min(
            slot.height,
            max(18, floor(slot.height * knobProportion)))
        let travel = max(0, slot.height - knobHeight)
        let knob = CGRect(
            x: floor(slot.midX - 1.5),
            y: floor(slot.minY + travel * CGFloat(doubleValue)),
            width: 3,
            height: knobHeight)
        let color: NSColor = effectiveAppearance.bestMatch(
            from: [.darkAqua, .aqua]) == .darkAqua
            ? .white.withAlphaComponent(0.42)
            : .black.withAlphaComponent(0.36)
        color.setFill()
        NSBezierPath(
            roundedRect: knob,
            xRadius: knob.width / 2,
            yRadius: knob.width / 2).fill()
    }
}

nonisolated struct NvimMateListViewport: Equatable, Sendable {
    private(set) var itemCount = 0
    private(set) var visibleCount = 1
    private(set) var firstIndex = 0

    var maximumFirstIndex: Int { max(0, itemCount - visibleCount) }
    var canScroll: Bool { itemCount > visibleCount }
    var knobProportion: Double {
        guard itemCount > 0 else { return 1 }
        return min(1, Double(visibleCount) / Double(itemCount))
    }
    var fraction: Double {
        guard maximumFirstIndex > 0 else { return 0 }
        return Double(firstIndex) / Double(maximumFirstIndex)
    }

    mutating func update(itemCount: Int, visibleCount: Int) {
        self.itemCount = max(0, itemCount)
        self.visibleCount = max(1, visibleCount)
        firstIndex = min(firstIndex, maximumFirstIndex)
    }

    mutating func reset() {
        firstIndex = 0
    }

    mutating func reveal(_ index: Int) {
        guard index >= 0, index < itemCount else { return }
        if index < firstIndex {
            firstIndex = index
        } else if index >= firstIndex + visibleCount {
            firstIndex = index - visibleCount + 1
        }
    }

    @discardableResult
    mutating func scroll(by rows: Int) -> Bool {
        let next = min(max(0, firstIndex + rows), maximumFirstIndex)
        guard next != firstIndex else { return false }
        firstIndex = next
        return true
    }

    mutating func setFraction(_ fraction: Double) {
        let bounded = min(max(0, fraction), 1)
        firstIndex = Int((bounded * Double(maximumFirstIndex)).rounded())
    }

    func itemIndex(atY y: CGFloat, rowHeight: CGFloat,
                   verticalPadding: CGFloat) -> Int? {
        guard rowHeight > 0 else { return nil }
        let contentY = y - verticalPadding / 2
        guard contentY >= 0 else { return nil }
        let row = Int(floor(contentY / rowHeight))
        guard row >= 0, row < visibleCount else { return nil }
        let index = firstIndex + row
        return index < itemCount ? index : nil
    }
}
