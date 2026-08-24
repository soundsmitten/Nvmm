//
//  NvimMate
//  NvimMateSignatureView.swift
//
//  Native presentation for Blink's resolved signature-help state.
//

import Cocoa

nonisolated struct NvimMateSignatureMetrics: Equatable, Sendable {
    var rowHeight: CGFloat
    var preferredWidth: CGFloat
    var horizontalPadding: CGFloat

    static let standard = NvimMateSignatureMetrics(
        rowHeight: 24, preferredWidth: 560, horizontalPadding: 10)
}

nonisolated struct NvimMateSignatureLayout: Equatable, Sendable {
    var frame: CGRect
    var visibleRows: Int
}

nonisolated enum NvimMateSignaturePlacement {
    static let maximumVisibleRows = 8
    static let verticalPadding: CGFloat = 8
    static let gap: CGFloat = 2

    static func layout(
        anchor: CGRect, within container: CGRect, itemCount: Int,
        metrics: NvimMateSignatureMetrics = .standard,
        avoiding avoidFrame: CGRect? = nil
    ) -> NvimMateSignatureLayout? {
        guard itemCount > 0, container.width > 0, container.height > 0 else {
            return nil
        }

        let desiredRows = min(maximumVisibleRows, itemCount)
        let desiredHeight = height(forRows: desiredRows, metrics: metrics)
        let below = max(0, anchor.minY - container.minY - gap)
        let above = max(0, container.maxY - anchor.maxY - gap)
        let avoidIsBelow = avoidFrame.map {
            $0.intersects(CGRect(
                x: container.minX, y: container.minY,
                width: container.width, height: below))
        } ?? false
        let avoidIsAbove = avoidFrame.map {
            $0.intersects(CGRect(
                x: container.minX, y: anchor.maxY,
                width: container.width, height: above))
        } ?? false

        let placeBelow: Bool
        if avoidIsBelow != avoidIsAbove {
            placeBelow = !avoidIsBelow
        } else {
            placeBelow = below >= desiredHeight || below >= above
        }
        let availableHeight = placeBelow ? below : above
        let rowsThatFit = Int(floor(
            max(0, availableHeight - verticalPadding) / metrics.rowHeight))
        let visibleRows = max(1, min(desiredRows, rowsThatFit))
        let width = min(metrics.preferredWidth, container.width)
        let height = min(
            height(forRows: visibleRows, metrics: metrics), availableHeight)
        let desiredX = anchor.minX - metrics.horizontalPadding
        let x = min(max(desiredX, container.minX), container.maxX - width)
        let y = placeBelow
            ? anchor.minY - gap - height
            : anchor.maxY + gap

        return NvimMateSignatureLayout(
            frame: CGRect(x: x, y: y, width: width, height: height).integral,
            visibleRows: visibleRows)
    }

    static func height(
        forRows rows: Int,
        metrics: NvimMateSignatureMetrics = .standard
    ) -> CGFloat {
        CGFloat(rows) * metrics.rowHeight + verticalPadding
    }
}

final class NvimMateSignatureView: NSVisualEffectView {
    private let rowsView = NvimMateSignatureRowsView(frame: .zero)
    private(set) var metrics = NvimMateSignatureMetrics.standard
    private var labelFont = NSFont.systemFont(ofSize: 13)
    private var cellWidth: CGFloat = 10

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
        layer?.borderColor = NSColor.separatorColor
            .withAlphaComponent(0.55).cgColor
        isHidden = true

        rowsView.frame = bounds
        rowsView.autoresizingMask = [.width, .height]
        addSubview(rowsView)

        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(String(localized: "Signatures"))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    nonisolated deinit {}

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateLayer() {
        super.updateLayer()
        layer?.borderColor = NSColor.separatorColor
            .withAlphaComponent(0.55).cgColor
    }

    func setEditorFont(_ font: NSFont, cellSize: NSSize) {
        metrics = NvimMateSignatureMetrics(
            rowHeight: max(24, ceil(cellSize.height + 4)),
            preferredWidth: max(240, ceil(cellSize.width * 18)),
            horizontalPadding: max(12, ceil(cellSize.width * 0.75)))
        labelFont = font
        cellWidth = max(1, cellSize.width)
        rowsView.setEditorFont(font, metrics: metrics)
    }

    func metrics(fitting state: NvimMateSignatureState) ->
        NvimMateSignatureMetrics {
        var fitted = metrics
        let widest = state.items.reduce(CGFloat.zero) { width, item in
            max(width, ceil((item.label as NSString).size(
                withAttributes: [.font: labelFont]).width)
                + fitted.horizontalPadding * 2)
        }
        fitted.preferredWidth = min(
            max(max(240, ceil(cellWidth * 18)), widest),
            ceil(cellWidth * 72))
        return fitted
    }

    func apply(_ state: NvimMateSignatureState, maximumVisibleRows: Int) {
        rowsView.apply(state, maximumVisibleRows: maximumVisibleRows)
        guard state.isVisible, !state.items.isEmpty else {
            isHidden = true
            setAccessibilityValue(nil)
            return
        }
        isHidden = false
        setAccessibilityValue(state.activeIndex.flatMap {
            state.items.indices.contains($0) ? state.items[$0].label : nil
        })
    }
}

private final class NvimMateSignatureRowsView: NSView {
    private var signatureState = NvimMateSignatureState.hidden
    private var maximumRows = NvimMateSignaturePlacement.maximumVisibleRows
    private var firstVisibleIndex = 0
    private var metrics = NvimMateSignatureMetrics.standard
    private var labelFont = NSFont.systemFont(ofSize: 13)
    private var activeFont = NSFont.boldSystemFont(ofSize: 13)

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setEditorFont(_ font: NSFont,
                       metrics: NvimMateSignatureMetrics) {
        self.metrics = metrics
        labelFont = font
        let descriptor = font.fontDescriptor.withSymbolicTraits(.bold)
        activeFont = NSFont(descriptor: descriptor, size: font.pointSize)
            ?? font
        needsDisplay = true
    }

    func apply(_ state: NvimMateSignatureState, maximumVisibleRows: Int) {
        signatureState = state
        maximumRows = max(1, maximumVisibleRows)
        if let active = state.activeIndex,
           state.items.indices.contains(active) {
            firstVisibleIndex = min(
                max(0, active - maximumRows / 2),
                max(0, state.items.count - maximumRows))
        } else {
            firstVisibleIndex = 0
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard signatureState.isVisible else { return }
        let end = min(
            signatureState.items.count, firstVisibleIndex + maximumRows)
        for (row, index) in (firstVisibleIndex..<end).enumerated() {
            let rowRect = CGRect(
                x: 0,
                y: NvimMateSignaturePlacement.verticalPadding / 2
                    + CGFloat(row) * metrics.rowHeight,
                width: bounds.width,
                height: metrics.rowHeight)
            guard rowRect.intersects(dirtyRect) else { continue }
            draw(signatureState.items[index], in: rowRect,
                 active: index == signatureState.activeIndex)
        }
    }

    private func draw(_ item: NvimMateSignatureItem, in rowRect: CGRect,
                      active: Bool) {
        if active {
            NSColor.selectedContentBackgroundColor
                .withAlphaComponent(0.18).setFill()
            rowRect.fill()
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSMutableAttributedString(
            string: item.label,
            attributes: [
                .font: labelFont,
                .foregroundColor: active
                    ? NSColor.labelColor : NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph,
            ])
        if active, let range = item.activeParameterRange,
           let nsRange = attributedRange(range, in: item.label) {
            text.addAttributes([
                .font: activeFont,
                .foregroundColor: NSColor.controlAccentColor,
            ], range: nsRange)
        }

        let textRect = CGRect(
            x: metrics.horizontalPadding,
            y: rowRect.minY
                + max(0, (rowRect.height - labelFont.pointSize - 4) / 2),
            width: max(0, rowRect.width - metrics.horizontalPadding * 2),
            height: rowRect.height)
        text.draw(with: textRect, options: [
            .usesLineFragmentOrigin, .truncatesLastVisibleLine,
        ])
    }

    private func attributedRange(
        _ byteRange: Range<Int>, in string: String
    ) -> NSRange? {
        guard byteRange.lowerBound >= 0,
              byteRange.upperBound <= string.utf8.count else { return nil }
        let utf8 = string.utf8
        let lowerUTF8 = utf8.index(
            utf8.startIndex, offsetBy: byteRange.lowerBound)
        let upperUTF8 = utf8.index(
            utf8.startIndex, offsetBy: byteRange.upperBound)
        guard let lower = String.Index(lowerUTF8, within: string),
              let upper = String.Index(upperUTF8, within: string)
        else { return nil }
        return NSRange(lower..<upper, in: string)
    }
}
