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

nonisolated struct NvimMateCompletionMenuMetrics: Equatable, Sendable {
    var rowHeight: CGFloat
    var preferredWidth: CGFloat
    var horizontalPadding: CGFloat
    var iconGutterWidth: CGFloat

    static let standard = NvimMateCompletionMenuMetrics(
        rowHeight: 24, preferredWidth: 420, horizontalPadding: 0,
        iconGutterWidth: 0)

    var leadingOffset: CGFloat { horizontalPadding + iconGutterWidth }
}

nonisolated enum NvimMateCompletionMenuPlacement {
    static let maximumVisibleRows = 10
    static let verticalPadding: CGFloat = 8
    static let gap: CGFloat = 2

    static func layout(caret: CGRect, within container: CGRect,
                       itemCount: Int,
                       metrics: NvimMateCompletionMenuMetrics = .standard) ->
        NvimMateCompletionMenuLayout? {
        guard itemCount > 0, container.width > 0, container.height > 0 else {
            return nil
        }

        let desiredRows = min(maximumVisibleRows, itemCount)
        let desiredHeight = height(forRows: desiredRows, metrics: metrics)
        let below = max(0, caret.minY - container.minY - gap)
        let above = max(0, container.maxY - caret.maxY - gap)
        let placeBelow = below >= desiredHeight || below >= above
        let availableHeight = placeBelow ? below : above
        let rowsThatFit = Int(floor(
            max(0, availableHeight - verticalPadding) / metrics.rowHeight))
        let visibleRows = max(1, min(desiredRows, rowsThatFit))
        let width = min(metrics.preferredWidth, container.width)
        let height = min(
            height(forRows: visibleRows, metrics: metrics), availableHeight)

        let desiredX = caret.minX - metrics.leadingOffset
        let x = min(max(desiredX, container.minX), container.maxX - width)
        let y = placeBelow
            ? caret.minY - gap - height
            : caret.maxY + gap
        return NvimMateCompletionMenuLayout(
            frame: CGRect(x: x, y: y, width: width, height: height).integral,
            visibleRows: visibleRows)
    }

    static func height(
        forRows rows: Int,
        metrics: NvimMateCompletionMenuMetrics = .standard
    ) -> CGFloat {
        CGFloat(rows) * metrics.rowHeight + verticalPadding
    }
}

final class NvimMateCompletionMenuView: NSVisualEffectView {
    private var completionState = NvimMateCompletionState.hidden
    private let rowsView = NvimMateCompletionRowsView(frame: .zero)
    private let verticalScroller = NvimMateListScroller(frame: .zero)
    private(set) var metrics = NvimMateCompletionMenuMetrics.standard
    private var labelFont = NSFont.systemFont(ofSize: 13)
    private var detailFont = NSFont.systemFont(ofSize: 12)
    private var cellWidth: CGFloat = 10
    private var preciseScrollRemainder: CGFloat = 0
    var onSelect: ((UInt64, Int) -> Void)?
    var onAccept: ((UInt64, Int) -> Void)?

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

        // NSVisualEffectView owns material compositing. Keep completion text in
        // a plain child view so AppKit does not replace its draw pass while
        // updating the visual-effect backdrop.
        rowsView.frame = bounds
        rowsView.autoresizingMask = [.width, .height]
        addSubview(rowsView)

        verticalScroller.scrollerStyle = .overlay
        verticalScroller.controlSize = .mini
        updateScrollerKnobStyle()
        verticalScroller.target = self
        verticalScroller.action = #selector(scrollbarChanged(_:))
        verticalScroller.isHidden = true
        addSubview(verticalScroller)

        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(String(localized: "Completions"))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    nonisolated deinit {}

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateScrollerKnobStyle()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        return super.hitTest(point) ?? self
    }

    override func layout() {
        super.layout()
        let width = NSScroller.scrollerWidth(
            for: verticalScroller.controlSize,
            scrollerStyle: verticalScroller.scrollerStyle)
        verticalScroller.frame = CGRect(
            x: bounds.maxX - width - 2, y: bounds.minY + 5,
            width: width, height: max(0, bounds.height - 10))
    }

    override func mouseDown(with event: NSEvent) {
        let point = rowsView.convert(event.locationInWindow, from: nil)
        guard let index = rowsView.itemIndex(at: point) else { return }
        if event.clickCount >= 2 {
            onAccept?(completionState.generation, index)
        } else {
            onSelect?(completionState.generation, index)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let rows = scrollRows(for: event)
        guard rows != 0, rowsView.scroll(by: rows) else { return }
        updateScroller()
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
    }

    func setEditorFont(_ font: NSFont, cellSize: NSSize) {
        let rowHeight = max(24, ceil(cellSize.height + 4))
        let padding = max(10, ceil(cellSize.width * 0.4))
        let gutter = max(22, ceil(cellSize.width * 1.25))
        metrics = NvimMateCompletionMenuMetrics(
            rowHeight: rowHeight,
            preferredWidth: max(320, ceil(cellSize.width * 28)),
            horizontalPadding: padding,
            iconGutterWidth: gutter)
        labelFont = font
        detailFont = NSFont(descriptor: font.fontDescriptor,
                            size: max(11, font.pointSize * 0.9)) ?? font
        cellWidth = max(1, cellSize.width)
        rowsView.setEditorFont(font, metrics: metrics)
    }

    func metrics(fitting state: NvimMateCompletionState) ->
        NvimMateCompletionMenuMetrics {
        var fitted = metrics
        let widest = state.items.reduce(CGFloat.zero) { width, item in
            let labelWidth = ceil((item.label as NSString).size(
                withAttributes: [.font: labelFont]).width)
            let detailWidth = item.labelDetail.isEmpty ? 0 : ceil(
                ("  \(item.labelDetail)" as NSString).size(
                    withAttributes: [.font: detailFont]).width)
            let metadata = [item.kind,
                            item.sourceName.isEmpty ? item.sourceID : item.sourceName]
                .filter { !$0.isEmpty }.joined(separator: "  ")
            let metadataWidth = metadata.isEmpty
                ? 0 : NvimMateCompletionRowsView.metadataWidth
            return max(width, fitted.leadingOffset + labelWidth + detailWidth
                       + metadataWidth + fitted.horizontalPadding)
        }
        fitted.preferredWidth = min(
            max(max(320, ceil(cellWidth * 28)), widest),
            ceil(cellWidth * 72))
        return fitted
    }

    func apply(_ state: NvimMateCompletionState, maximumVisibleRows: Int) {
        completionState = state
        rowsView.apply(state, maximumVisibleRows: maximumVisibleRows)
        updateScroller()

        guard state.isVisible, !state.items.isEmpty else {
            isHidden = true
            setAccessibilityValue(nil)
            return
        }

        isHidden = false
        setAccessibilityValue(state.selectedIndex.flatMap {
            state.items.indices.contains($0) ? state.items[$0].label : nil
        })
    }

    @objc private func scrollbarChanged(_ sender: NSScroller) {
        switch sender.hitPart {
        case .decrementLine: _ = rowsView.scroll(by: -1)
        case .incrementLine: _ = rowsView.scroll(by: 1)
        case .decrementPage: _ = rowsView.scroll(by: -rowsView.visibleCount)
        case .incrementPage: _ = rowsView.scroll(by: rowsView.visibleCount)
        default: rowsView.setScrollFraction(sender.doubleValue)
        }
        updateScroller()
    }

    private func updateScroller() {
        verticalScroller.isHidden = !rowsView.canScroll
        verticalScroller.knobProportion = rowsView.knobProportion
        verticalScroller.doubleValue = rowsView.scrollFraction
        verticalScroller.needsDisplay = true
    }

    private func updateScrollerKnobStyle() {
        verticalScroller.knobStyle = effectiveAppearance.bestMatch(
            from: [.darkAqua, .aqua]) == .darkAqua ? .light : .dark
    }

    private func scrollRows(for event: NSEvent) -> Int {
        if event.hasPreciseScrollingDeltas {
            if event.phase == .began { preciseScrollRemainder = 0 }
            preciseScrollRemainder += event.scrollingDeltaY
            let rows = Int(preciseScrollRemainder / metrics.rowHeight)
            preciseScrollRemainder -= CGFloat(rows) * metrics.rowHeight
            return -rows
        }
        return event.scrollingDeltaY > 0 ? -1
            : (event.scrollingDeltaY < 0 ? 1 : 0)
    }
}

private final class NvimMateCompletionRowsView: NSView {
    fileprivate static let metadataWidth: CGFloat = 120
    private static let scrollerGutter: CGFloat = 16
    private static let kindIcons = [
        "Text": "T", "Method": "m", "Function": "ƒ", "Constructor": "C",
        "Field": "F", "Variable": "𝑥", "Class": "C", "Interface": "I",
        "Module": "M", "Property": "P", "Unit": "U", "Value": "V",
        "Enum": "E", "Keyword": "K", "Snippet": "{…}", "Color": "●",
        "File": "▤", "Reference": "↗", "Folder": "▰", "EnumMember": "E",
        "Constant": "π", "Struct": "S", "Event": "⚡", "Operator": "±",
        "TypeParameter": "T",
    ]

    private var completionState = NvimMateCompletionState.hidden
    private var viewport = NvimMateListViewport()
    private var metrics = NvimMateCompletionMenuMetrics.standard
    private var labelFont = NSFont.systemFont(ofSize: 13)
    private var detailFont = NSFont.systemFont(ofSize: 12)
    private var metadataFont = NSFont.systemFont(ofSize: 11)
    private var iconFont = NSFont.systemFont(ofSize: 12, weight: .medium)

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var canScroll: Bool { viewport.canScroll }
    var visibleCount: Int { viewport.visibleCount }
    var knobProportion: CGFloat { CGFloat(viewport.knobProportion) }
    var scrollFraction: Double { viewport.fraction }

    func setEditorFont(_ font: NSFont,
                       metrics: NvimMateCompletionMenuMetrics) {
        self.metrics = metrics
        labelFont = font
        detailFont = NSFont(descriptor: font.fontDescriptor,
                            size: max(11, font.pointSize * 0.9)) ?? font
        metadataFont = .systemFont(
            ofSize: max(11, font.pointSize * 0.65))
        iconFont = .systemFont(
            ofSize: max(12, font.pointSize * 0.75), weight: .medium)
        needsDisplay = true
    }

    func apply(_ state: NvimMateCompletionState, maximumVisibleRows: Int) {
        let generationChanged = state.generation != completionState.generation
        completionState = state
        viewport.update(
            itemCount: state.items.count,
            visibleCount: max(1, maximumVisibleRows))

        guard state.isVisible, !state.items.isEmpty else {
            viewport.reset()
            needsDisplay = true
            return
        }

        if generationChanged { viewport.reset() }
        keepSelectionVisible()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard completionState.isVisible else { return }

        let range = visibleRange
        for (row, index) in range.enumerated() {
            let rowRect = CGRect(
                x: 0,
                y: NvimMateCompletionMenuPlacement.verticalPadding / 2
                    + CGFloat(row) * metrics.rowHeight,
                width: bounds.width,
                height: metrics.rowHeight)
            guard rowRect.intersects(dirtyRect) else { continue }
            draw(completionState.items[index], in: rowRect,
                 selected: index == completionState.selectedIndex)
        }
    }

    private var visibleRange: Range<Int> {
        let end = min(completionState.items.count,
                      viewport.firstIndex + viewport.visibleCount)
        return viewport.firstIndex..<end
    }

    private func keepSelectionVisible() {
        guard let selected = completionState.selectedIndex,
              completionState.items.indices.contains(selected) else {
            return
        }
        viewport.reveal(selected)
    }

    func itemIndex(at point: CGPoint) -> Int? {
        viewport.itemIndex(
            atY: point.y, rowHeight: metrics.rowHeight,
            verticalPadding: NvimMateCompletionMenuPlacement.verticalPadding)
    }

    @discardableResult
    func scroll(by rows: Int) -> Bool {
        guard viewport.scroll(by: rows) else { return false }
        needsDisplay = true
        return true
    }

    func setScrollFraction(_ fraction: Double) {
        viewport.setFraction(fraction)
        needsDisplay = true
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
            .font: labelFont,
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
                    .font: detailFont,
                    .foregroundColor: secondaryColor,
                ]))
        }

        let icon = Self.kindIcons[item.kind] ?? "·"
        let iconParagraph = NSMutableParagraphStyle()
        iconParagraph.alignment = .center
        let iconRect = CGRect(
            x: metrics.horizontalPadding,
            y: rowRect.minY + max(0, (rowRect.height - iconFont.pointSize - 3) / 2),
            width: metrics.iconGutterWidth,
            height: rowRect.height)
        (icon as NSString).draw(
            with: iconRect,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [
                .font: iconFont,
                .foregroundColor: secondaryColor,
                .paragraphStyle: iconParagraph,
            ])

        let metadata = [item.kind,
                        item.sourceName.isEmpty ? item.sourceID : item.sourceName]
            .filter { !$0.isEmpty }.joined(separator: "  ")
        let showsMetadata = !metadata.isEmpty && rowRect.width >= 260
        let metadataSpace = showsMetadata ? Self.metadataWidth : 0
        let trailingPadding = metrics.horizontalPadding
            + (viewport.canScroll ? Self.scrollerGutter : 0)
        let textRect = CGRect(
            x: metrics.leadingOffset,
            y: rowRect.minY + max(0, (rowRect.height - labelFont.pointSize - 4) / 2),
            width: max(0, rowRect.width - metrics.leadingOffset
                       - trailingPadding - metadataSpace),
            height: rowRect.height)
        text.draw(with: textRect, options: [
            .usesLineFragmentOrigin, .truncatesLastVisibleLine,
        ])

        guard showsMetadata else { return }
        let metadataParagraph = NSMutableParagraphStyle()
        metadataParagraph.alignment = .right
        metadataParagraph.lineBreakMode = .byTruncatingHead
        let metadataRect = CGRect(
            x: rowRect.maxX - trailingPadding - Self.metadataWidth,
            y: rowRect.minY + max(0, (rowRect.height - metadataFont.pointSize - 3) / 2),
            width: Self.metadataWidth,
            height: rowRect.height)
        (metadata as NSString).draw(
            with: metadataRect,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [
                .font: metadataFont,
                .foregroundColor: secondaryColor,
                .paragraphStyle: metadataParagraph,
            ])
    }
}
