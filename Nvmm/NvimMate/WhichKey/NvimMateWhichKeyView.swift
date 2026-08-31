//
//  NvimMate
//  NvimMateWhichKeyView.swift
//
//  Native presentation for which-key.nvim's resolved key hints, docked to
//  the bottom of the editor window as a HUD rather than anchored to the
//  cursor: which-key is a modal "what can I press next" surface, not
//  something tied to a text position the way hover or completion are.
//

import Cocoa

nonisolated struct NvimMateWhichKeyMetrics: Equatable, Sendable {
    var minimumWidth: CGFloat
    var maximumWidth: CGFloat
    var maximumHeight: CGFloat
    var rowHeight: CGFloat
    var rowSpacing: CGFloat
    var columnSpacing: CGFloat
    var horizontalPadding: CGFloat
    var verticalPadding: CGFloat

    static let standard = NvimMateWhichKeyMetrics(
        minimumWidth: 220, maximumWidth: 880,
        maximumHeight: 260, rowHeight: 22, rowSpacing: 3,
        columnSpacing: 22, horizontalPadding: 16, verticalPadding: 12)

    /// The largest number of rows a single column may hold before the grid
    /// wraps into an additional column.
    var maximumRows: Int {
        let usable = maximumHeight - verticalPadding * 2
        let rows = Int((usable / (rowHeight + rowSpacing)).rounded(.down))
        return max(4, rows)
    }
}

/// Docks the HUD to the bottom-center of the editor window, flush with the
/// bottom edge, rather than positioning it relative to any text anchor.
nonisolated enum NvimMateWhichKeyPlacement {
    static func frame(
        within container: CGRect, contentSize: CGSize,
        metrics: NvimMateWhichKeyMetrics = .standard
    ) -> CGRect? {
        guard container.width > 0, container.height > 0,
              contentSize.width > 0, contentSize.height > 0 else { return nil }
        let width = min(contentSize.width, container.width)
        let height = min(contentSize.height, container.height)
        let x = min(
            max(container.midX - width / 2, container.minX),
            container.maxX - width)
        let y = container.minY
        return CGRect(x: x, y: y, width: width, height: height).integral
    }
}

@MainActor final class NvimMateWhichKeyView: NSVisualEffectView {
    private let scrollView = NSScrollView(frame: .zero)
    private let contentStack = NSStackView(frame: .zero)
    private let columnsStack = NSStackView(frame: .zero)
    private let breadcrumb = NSTextField(labelWithString: "")
    private(set) var metrics = NvimMateWhichKeyMetrics.standard
    private var keyFont = NSFont.monospacedSystemFont(
        ofSize: 13, weight: .semibold)
    private var descFont = NSFont.systemFont(ofSize: 13)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor
            .withAlphaComponent(0.55).cgColor
        isHidden = true
        alphaValue = 0

        breadcrumb.textColor = .secondaryLabelColor
        breadcrumb.isHidden = true

        columnsStack.orientation = .horizontal
        columnsStack.alignment = .top
        columnsStack.spacing = metrics.columnSpacing

        contentStack.orientation = .vertical
        contentStack.alignment = .centerX
        contentStack.spacing = 6
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(breadcrumb)
        contentStack.addArrangedSubview(columnsStack)
        contentStack.edgeInsets = NSEdgeInsets(
            top: metrics.verticalPadding, left: metrics.horizontalPadding,
            bottom: metrics.verticalPadding, right: metrics.horizontalPadding)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.documentView = contentStack
        scrollView.frame = bounds
        scrollView.autoresizingMask = [.width, .height]
        addSubview(scrollView)

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Key Hints"))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    nonisolated deinit {}

    override func updateLayer() {
        super.updateLayer()
        layer?.borderColor = NSColor.separatorColor
            .withAlphaComponent(0.55).cgColor
    }

    func setEditorFont(_ font: NSFont, cellSize: CGSize) {
        keyFont = NSFont.monospacedSystemFont(
            ofSize: font.pointSize, weight: .semibold)
        descFont = NSFont.systemFont(ofSize: font.pointSize)
        breadcrumb.font = NSFont.monospacedSystemFont(
            ofSize: max(10, font.pointSize - 2), weight: .medium)
        metrics = NvimMateWhichKeyMetrics(
            minimumWidth: max(200, ceil(cellSize.width * 24)),
            maximumWidth: max(700, ceil(cellSize.width * 88)),
            maximumHeight: max(200, ceil(cellSize.height * 13)),
            rowHeight: max(18, ceil(cellSize.height * 1.1)),
            rowSpacing: 3,
            columnSpacing: max(16, ceil(cellSize.width * 2)),
            horizontalPadding: max(14, ceil(cellSize.width * 1.4)),
            verticalPadding: max(10, ceil(cellSize.height * 0.4)))
        columnsStack.spacing = metrics.columnSpacing
        contentStack.edgeInsets = NSEdgeInsets(
            top: metrics.verticalPadding, left: metrics.horizontalPadding,
            bottom: metrics.verticalPadding, right: metrics.horizontalPadding)
    }

    func contentSize(fitting state: NvimMateWhichKeyState) -> CGSize {
        guard !state.items.isEmpty else {
            return CGSize(
                width: metrics.minimumWidth,
                height: metrics.rowHeight + metrics.verticalPadding * 2)
        }
        let columns = Self.columnize(
            state.items, maximumRows: metrics.maximumRows)
        let hasBreadcrumb = !state.prefix.isEmpty
        let breadcrumbHeight: CGFloat = hasBreadcrumb ? 16 : 0
        let breadcrumbSpacing: CGFloat = hasBreadcrumb ? 6 : 0
        let tallestColumn = CGFloat(columns.map(\.count).max() ?? 0)
        let itemsHeight = tallestColumn * metrics.rowHeight
            + max(0, tallestColumn - 1) * metrics.rowSpacing
        let height = min(
            metrics.maximumHeight,
            breadcrumbHeight + breadcrumbSpacing + itemsHeight
                + metrics.verticalPadding * 2)

        let columnWidths = columns.map { column in
            column.reduce(into: CGFloat(0)) { result, item in
                let keyWidth = (item.key as NSString).size(
                    withAttributes: [.font: keyFont]).width
                let descWidth = (item.desc as NSString).size(
                    withAttributes: [.font: descFont]).width
                result = max(result, keyWidth + 12 + descWidth)
            }
        }
        let totalColumnsWidth = columnWidths.reduce(0, +)
            + CGFloat(max(0, columns.count - 1)) * metrics.columnSpacing
        let width = min(
            metrics.maximumWidth,
            max(metrics.minimumWidth,
                ceil(totalColumnsWidth) + metrics.horizontalPadding * 2))
        return CGSize(width: width, height: height)
    }

    func apply(_ state: NvimMateWhichKeyState) {
        guard state.isVisible, !state.items.isEmpty else {
            isHidden = true
            alphaValue = 0
            clearColumns()
            setAccessibilityValue(nil)
            return
        }

        let wasHidden = isHidden
        clearColumns()
        let columns = Self.columnize(
            state.items, maximumRows: metrics.maximumRows)
        for column in columns {
            columnsStack.addArrangedSubview(makeColumn(for: column))
        }

        if state.prefix.isEmpty {
            breadcrumb.isHidden = true
            breadcrumb.stringValue = ""
        } else {
            breadcrumb.isHidden = false
            breadcrumb.stringValue = state.prefix.joined(separator: " ")
        }

        isHidden = false
        setAccessibilityValue(
            state.items.map { "\($0.key) \($0.desc)" }.joined(
                separator: ", "))

        guard wasHidden else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else {
            alphaValue = 1
            return
        }
        alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(
                name: .easeOut)
            animator().alphaValue = 1
        }
    }

    /// Fills columns top-to-bottom before wrapping, so the grid reads left
    /// to right the way which-key's own terminal layout does.
    private static func columnize(
        _ items: [NvimMateWhichKeyItem], maximumRows: Int
    ) -> [[NvimMateWhichKeyItem]] {
        guard !items.isEmpty else { return [] }
        let rows = max(1, maximumRows)
        let columnCount = Int((Double(items.count) / Double(rows))
            .rounded(.up))
        var columns = Array(repeating: [NvimMateWhichKeyItem](), count:
            max(1, columnCount))
        for (index, item) in items.enumerated() {
            columns[index / rows].append(item)
        }
        return columns
    }

    private func clearColumns() {
        for view in columnsStack.arrangedSubviews {
            columnsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func makeColumn(for items: [NvimMateWhichKeyItem]) -> NSView {
        let column = NSStackView(views: items.map(makeRow))
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = metrics.rowSpacing
        return column
    }

    private func makeRow(for item: NvimMateWhichKeyItem) -> NSView {
        let keyLabel = NSTextField(labelWithString: item.key)
        keyLabel.font = keyFont
        keyLabel.textColor = item.isGroup
            ? .secondaryLabelColor : .labelColor

        let descLabel = NSTextField(labelWithString: item.desc)
        descLabel.font = descFont
        descLabel.textColor = .labelColor
        descLabel.lineBreakMode = .byTruncatingTail

        let row = NSStackView(views: [keyLabel, descLabel])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 12
        row.heightAnchor.constraint(
            greaterThanOrEqualToConstant: metrics.rowHeight).isActive = true
        return row
    }
}
