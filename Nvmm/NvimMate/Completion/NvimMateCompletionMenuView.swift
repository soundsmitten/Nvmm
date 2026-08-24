//
//  NvimMate
//  NvimMateCompletionMenuView.swift
//
//  A plain native mirror of Blink's ranked completion list.
//

import Cocoa

nonisolated struct NvimMateCompletionMenuLayout: Equatable, Sendable {
    var frame: CGRect
    var visibleRows: Int
}

nonisolated enum NvimMateCompletionMenuPlacement {
    static let maximumVisibleRows = 10
    static let rowHeight: CGFloat = 24
    static let verticalPadding: CGFloat = 8
    static let preferredWidth: CGFloat = 420
    static let gap: CGFloat = 2

    static func layout(caret: CGRect, within container: CGRect,
                       itemCount: Int) -> NvimMateCompletionMenuLayout? {
        guard itemCount > 0, container.width > 0, container.height > 0 else {
            return nil
        }

        let desiredRows = min(maximumVisibleRows, itemCount)
        let desiredHeight = height(forRows: desiredRows)
        let below = max(0, caret.minY - container.minY - gap)
        let above = max(0, container.maxY - caret.maxY - gap)
        let placeBelow = below >= desiredHeight || below >= above
        let availableHeight = placeBelow ? below : above
        let rowsThatFit = Int(floor(
            max(0, availableHeight - verticalPadding) / rowHeight))
        let visibleRows = max(1, min(desiredRows, rowsThatFit))
        let width = min(preferredWidth, container.width)
        let height = min(height(forRows: visibleRows), availableHeight)

        let x = min(max(caret.minX, container.minX), container.maxX - width)
        let y = placeBelow
            ? caret.minY - gap - height
            : caret.maxY + gap
        return NvimMateCompletionMenuLayout(
            frame: CGRect(x: x, y: y, width: width, height: height).integral,
            visibleRows: visibleRows)
    }

    static func height(forRows rows: Int) -> CGFloat {
        CGFloat(rows) * rowHeight + verticalPadding
    }
}

final class NvimMateCompletionMenuView: NSVisualEffectView {
    private static let horizontalPadding: CGFloat = 10
    private static let metadataWidth: CGFloat = 120
    private static let labelFont = NSFont.systemFont(ofSize: 13)
    private static let detailFont = NSFont.systemFont(ofSize: 12)
    private static let metadataFont = NSFont.systemFont(ofSize: 11)

    private var completionState = NvimMateCompletionState.hidden
    private var firstVisibleIndex = 0
    private var maximumRows = NvimMateCompletionMenuPlacement.maximumVisibleRows

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        isHidden = true

        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(String(localized: "Completions"))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    nonisolated deinit {}

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // This checkpoint mirrors Blink and must not steal mouse input from the
        // editor. Native selection and acceptance arrive in the next slice.
        nil
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
    }

    func apply(_ state: NvimMateCompletionState, maximumVisibleRows: Int) {
        let generationChanged = state.generation != completionState.generation
        completionState = state
        maximumRows = max(1, maximumVisibleRows)

        guard state.isVisible, !state.items.isEmpty else {
            firstVisibleIndex = 0
            isHidden = true
            setAccessibilityValue(nil)
            return
        }

        if generationChanged { firstVisibleIndex = 0 }
        keepSelectionVisible()
        isHidden = false
        setAccessibilityValue(state.selectedIndex.flatMap {
            state.items.indices.contains($0) ? state.items[$0].label : nil
        })
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard completionState.isVisible else { return }

        let range = visibleRange
        for (row, index) in range.enumerated() {
            let rowRect = CGRect(
                x: 0,
                y: NvimMateCompletionMenuPlacement.verticalPadding / 2
                    + CGFloat(row) * NvimMateCompletionMenuPlacement.rowHeight,
                width: bounds.width,
                height: NvimMateCompletionMenuPlacement.rowHeight)
            guard rowRect.intersects(dirtyRect) else { continue }
            draw(completionState.items[index], in: rowRect,
                 selected: index == completionState.selectedIndex)
        }
    }

    private var visibleRange: Range<Int> {
        let end = min(completionState.items.count,
                      firstVisibleIndex + maximumRows)
        return firstVisibleIndex..<end
    }

    private func keepSelectionVisible() {
        guard let selected = completionState.selectedIndex,
              completionState.items.indices.contains(selected) else {
            firstVisibleIndex = min(
                firstVisibleIndex,
                max(0, completionState.items.count - maximumRows))
            return
        }
        if selected < firstVisibleIndex {
            firstVisibleIndex = selected
        } else if selected >= firstVisibleIndex + maximumRows {
            firstVisibleIndex = selected - maximumRows + 1
        }
    }

    private func draw(_ item: NvimMateCompletionItem, in rowRect: CGRect,
                      selected: Bool) {
        if selected {
            NSColor.selectedContentBackgroundColor.setFill()
            rowRect.fill()
        }

        let primaryColor: NSColor = selected
            ? .alternateSelectedControlTextColor
            : (item.isDeprecated ? .secondaryLabelColor : .labelColor)
        let secondaryColor: NSColor = selected
            ? .alternateSelectedControlTextColor.withAlphaComponent(0.75)
            : .secondaryLabelColor
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        var primaryAttributes: [NSAttributedString.Key: Any] = [
            .font: Self.labelFont,
            .foregroundColor: primaryColor,
            .paragraphStyle: paragraph,
        ]
        if item.isDeprecated {
            primaryAttributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        let text = NSMutableAttributedString(
            string: item.label, attributes: primaryAttributes)
        if !item.labelDetail.isEmpty {
            text.append(NSAttributedString(
                string: "  \(item.labelDetail)",
                attributes: [
                    .font: Self.detailFont,
                    .foregroundColor: secondaryColor,
                ]))
        }

        let metadata = [item.kind,
                        item.sourceName.isEmpty ? item.sourceID : item.sourceName]
            .filter { !$0.isEmpty }.joined(separator: "  ")
        let showsMetadata = !metadata.isEmpty && rowRect.width >= 260
        let metadataSpace = showsMetadata ? Self.metadataWidth : 0
        let textRect = CGRect(
            x: Self.horizontalPadding,
            y: rowRect.minY + 4,
            width: max(0, rowRect.width - Self.horizontalPadding * 2
                       - metadataSpace),
            height: rowRect.height - 8)
        text.draw(with: textRect, options: [
            .usesLineFragmentOrigin, .truncatesLastVisibleLine,
        ])

        guard showsMetadata else { return }
        let metadataParagraph = NSMutableParagraphStyle()
        metadataParagraph.alignment = .right
        metadataParagraph.lineBreakMode = .byTruncatingHead
        let metadataRect = CGRect(
            x: rowRect.maxX - Self.horizontalPadding - Self.metadataWidth,
            y: rowRect.minY + 5,
            width: Self.metadataWidth,
            height: rowRect.height - 10)
        (metadata as NSString).draw(
            with: metadataRect,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [
                .font: Self.metadataFont,
                .foregroundColor: secondaryColor,
                .paragraphStyle: metadataParagraph,
            ])
    }
}
