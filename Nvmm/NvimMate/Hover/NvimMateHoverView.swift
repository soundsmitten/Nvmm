//
//  NvimMate
//  NvimMateHoverView.swift
//
//  Native Markdown presentation for resolved Neovim hover content.
//

import Cocoa

nonisolated struct NvimMateHoverMetrics: Equatable, Sendable {
    var minimumWidth: CGFloat
    var maximumWidth: CGFloat
    var maximumHeight: CGFloat
    var horizontalPadding: CGFloat
    var verticalPadding: CGFloat

    static let standard = NvimMateHoverMetrics(
        minimumWidth: 400, maximumWidth: 720,
        maximumHeight: 360, horizontalPadding: 14,
        verticalPadding: 8)
}

nonisolated enum NvimMateHoverPlacement {
    static let gap: CGFloat = 4

    static func frame(
        anchor: CGRect, within container: CGRect, contentSize: CGSize,
        metrics: NvimMateHoverMetrics = .standard
    ) -> CGRect? {
        guard container.width > 0, container.height > 0,
              contentSize.width > 0, contentSize.height > 0 else { return nil }
        let width = min(contentSize.width, container.width)
        let desiredHeight = min(contentSize.height, metrics.maximumHeight)
        let below = max(0, anchor.minY - container.minY - gap)
        let above = max(0, container.maxY - anchor.maxY - gap)
        let placeBelow = below > above
        let availableHeight = placeBelow ? below : above
        let height = min(desiredHeight, availableHeight)
        guard height > 0 else { return nil }
        let desiredX = anchor.minX - metrics.horizontalPadding
        let x = min(max(desiredX, container.minX), container.maxX - width)
        let y = placeBelow
            ? anchor.minY - gap - height
            : anchor.maxY + gap
        return CGRect(x: x, y: y, width: width, height: height).integral
    }
}

@MainActor final class NvimMateHoverView: NSVisualEffectView {
    private let scrollView = NSScrollView(frame: .zero)
    private let textView = NSTextView(frame: .zero)
    private(set) var metrics = NvimMateHoverMetrics.standard
    private var editorFont = NSFont.monospacedSystemFont(
        ofSize: 13, weight: .regular)
    private var rendered = NSAttributedString()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor
            .withAlphaComponent(0.55).cgColor
        isHidden = true

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView
        scrollView.frame = bounds
        scrollView.autoresizingMask = [.width, .height]
        addSubview(scrollView)

        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Hover Documentation"))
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
        editorFont = font
        metrics = NvimMateHoverMetrics(
            minimumWidth: max(360, ceil(cellSize.width * 36)),
            maximumWidth: max(600, ceil(cellSize.width * 72)),
            maximumHeight: max(180, ceil(cellSize.height * 18)),
            horizontalPadding: max(12, ceil(cellSize.width)),
            verticalPadding: max(
                6, min(10, ceil(cellSize.height * 0.2))))
        textView.textContainerInset = NSSize(
            width: metrics.horizontalPadding,
            height: metrics.verticalPadding)
    }

    func contentSize(fitting state: NvimMateHoverState) -> CGSize {
        rendered = NvimMateMarkdownRenderer.render(
            state.content, format: state.format, baseFont: editorFont)
        let maximumTextWidth = max(
            1, metrics.maximumWidth - metrics.horizontalPadding * 2)
        let naturalBounds = rendered.boundingRect(
            with: CGSize(
                width: maximumTextWidth,
                height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
        let width = min(
            metrics.maximumWidth,
            max(metrics.minimumWidth,
                ceil(naturalBounds.width) + metrics.horizontalPadding * 2))
        let textWidth = max(
            1, width - metrics.horizontalPadding * 2)
        let bounds = rendered.boundingRect(
            with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(
            width: width,
            height: max(
                editorFont.pointSize + metrics.verticalPadding * 2,
                ceil(bounds.height) + metrics.verticalPadding * 2))
    }

    func apply(_ state: NvimMateHoverState) {
        guard state.isVisible, !state.content.isEmpty else {
            isHidden = true
            textView.textStorage?.setAttributedString(NSAttributedString())
            setAccessibilityValue(nil)
            return
        }
        textView.textStorage?.setAttributedString(rendered)
        textView.scrollToBeginningOfDocument(nil)
        isHidden = false
        setAccessibilityValue(rendered.string)
    }
}

@MainActor private enum NvimMateMarkdownRenderer {
    private static let presentationIntentKey = NSAttributedString.Key("NSPresentationIntent")

    static func render(
        _ content: String, format: NvimMateHoverFormat, baseFont: NSFont
    ) -> NSAttributedString {
        let proseFont = NSFont.systemFont(ofSize: baseFont.pointSize)
        guard format == .markdown,
              let markdown = try? AttributedString(
                markdown: preservingSoftLineBreaks(in: content),
                options: .init(interpretedSyntax: .full)) else {
            return NSAttributedString(string: content, attributes: base(
                font: proseFont))
        }

        let result = NSMutableAttributedString(attributedString:
            NSAttributedString(markdown))
        trimOuterWhitespace(result)
        let fullRange = NSRange(location: 0, length: result.length)
        result.addAttributes(base(font: proseFont), range: fullRange)
        styleBlocks(
            result, proseFont: proseFont, codeFont: baseFont)
        styleInline(
            result, proseFont: proseFont, codeFont: baseFont)
        return result
    }

    private static func preservingSoftLineBreaks(in markdown: String)
        -> String {
        let lines = markdown.split(
            separator: "\n", omittingEmptySubsequences: false)
        var inFence = false
        return lines.enumerated().map { index, substring in
            let line = String(substring)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let isFence = trimmed.hasPrefix("```")
                || trimmed.hasPrefix("~~~")
            if isFence { inFence.toggle() }
            guard index < lines.count - 1,
                  !inFence, !isFence, !trimmed.isEmpty,
                  !line.hasSuffix("  "), !line.hasSuffix("\\")
            else { return line }
            return line + "  "
        }.joined(separator: "\n")
    }

    private static func trimOuterWhitespace(
        _ string: NSMutableAttributedString
    ) {
        let value = string.string as NSString
        let meaningful = value.rangeOfCharacter(
            from: CharacterSet.whitespacesAndNewlines.inverted)
        guard meaningful.location != NSNotFound else {
            string.deleteCharacters(in: NSRange(
                location: 0, length: string.length))
            return
        }
        let last = value.rangeOfCharacter(
            from: CharacterSet.whitespacesAndNewlines.inverted,
            options: .backwards)
        let end = NSMaxRange(last)
        if end < string.length {
            string.deleteCharacters(in: NSRange(
                location: end, length: string.length - end))
        }
        if meaningful.location > 0 {
            string.deleteCharacters(in: NSRange(
                location: 0, length: meaningful.location))
        }
    }

    private static func base(font: NSFont) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        paragraph.paragraphSpacing = 7
        return [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
    }

    private static func styleBlocks(
        _ string: NSMutableAttributedString, proseFont: NSFont,
        codeFont: NSFont
    ) {
        let range = NSRange(location: 0, length: string.length)
        string.enumerateAttribute(
            presentationIntentKey, in: range, options: []
        ) { value, range, _ in
            guard let intent = value as? PresentationIntent else { return }
            for component in intent.components {
                switch component.kind {
                case .header(let level):
                    let font = styledFont(
                        from: proseFont, bold: true,
                        size: proseFont.pointSize
                            + CGFloat(max(1, 4 - level)))
                    string.addAttribute(
                        .font, value: font,
                        range: range)
                case .codeBlock:
                    string.addAttributes([
                        .font: codeFont,
                        .backgroundColor: NSColor.textBackgroundColor
                            .withAlphaComponent(0.28),
                    ], range: range)
                case .blockQuote:
                    string.addAttribute(
                        .foregroundColor,
                        value: NSColor.secondaryLabelColor,
                        range: range)
                default:
                    break
                }
            }
        }
    }

    private static func styleInline(
        _ string: NSMutableAttributedString, proseFont: NSFont,
        codeFont: NSFont
    ) {
        let range = NSRange(location: 0, length: string.length)
        string.enumerateAttribute(
            .inlinePresentationIntent, in: range, options: []
        ) { value, range, _ in
            guard let raw = value as? NSNumber else { return }
            let intent = InlinePresentationIntent(rawValue: raw.uintValue)
            var font = proseFont
            if intent.contains(.code) {
                font = codeFont
                string.addAttribute(
                    .backgroundColor,
                    value: NSColor.textBackgroundColor.withAlphaComponent(0.35),
                    range: range)
            } else {
                font = styledFont(
                    from: proseFont,
                    bold: intent.contains(.stronglyEmphasized),
                    italic: intent.contains(.emphasized))
            }
            string.addAttribute(.font, value: font, range: range)
        }
    }

    private static func styledFont(
        from baseFont: NSFont, bold: Bool = false,
        italic: Bool = false, size: CGFloat? = nil
    ) -> NSFont {
        var traits: NSFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        let pointSize = size ?? baseFont.pointSize
        guard !traits.isEmpty else {
            return NSFont(
                descriptor: baseFont.fontDescriptor, size: pointSize)
                ?? baseFont
        }
        let descriptor = baseFont.fontDescriptor.withSymbolicTraits(traits)
        return NSFont(descriptor: descriptor, size: pointSize)
            ?? NSFont(descriptor: baseFont.fontDescriptor, size: pointSize)
            ?? baseFont
    }
}
