//
//  NvimMateTests
//  NvimMateHoverTests.swift
//

import XCTest
@testable import Nvmm

final class NvimMateHoverTests: XCTestCase {
    private func map(_ pairs: (String, MPValue)...) -> MPValue {
        .map(pairs.map { (.string($0.0), $0.1) })
    }

    private func event(
        _ value: MPValue, limits: NvimMateHoverLimits = .init()
    ) -> NvimMateHoverEvent? {
        NvimMateHoverEvent(arguments: [value], limits: limits)
    }

    func testParsesBoundedMarkdownSnapshot() {
        XCTAssertEqual(event(map(
            ("type", .string("show")),
            ("generation", .int(4)),
            ("content", .string("**User** documentation")),
            ("format", .string("markdown")))), .show(
                generation: 4, content: "**User** documentation",
                format: .markdown))
    }

    func testRejectsUnknownFormatAndOversizedContent() {
        XCTAssertNil(event(map(
            ("type", .string("show")),
            ("generation", .int(1)),
            ("content", .string("docs")),
            ("format", .string("html")))))

        var limits = NvimMateHoverLimits()
        limits.maximumTextBytes = 4
        XCTAssertNil(event(map(
            ("type", .string("show")),
            ("generation", .int(1)),
            ("content", .string("12345")),
            ("format", .string("plaintext"))), limits: limits))
    }

    func testReducerUsesNewestGeneration() {
        var model = NvimMateHoverModel()
        XCTAssertEqual(model.apply(.show(
            generation: 2, content: "docs", format: .markdown)),
                       NvimMateHoverState(
                        generation: 2, content: "docs", format: .markdown,
                        isVisible: true))
        XCTAssertNil(model.apply(.hide(generation: 2)))
        XCTAssertEqual(model.apply(.hide(generation: 3)),
                       NvimMateHoverState(
                        generation: 3, content: "", format: .markdown,
                        isVisible: false))
    }

    func testPlacementPrefersRoomBelowCursor() {
        let frame = NvimMateHoverPlacement.frame(
            anchor: CGRect(x: 100, y: 400, width: 8, height: 20),
            within: CGRect(x: 0, y: 0, width: 900, height: 700),
            contentSize: CGSize(width: 600, height: 260))

        XCTAssertEqual(frame,
                       CGRect(x: 86, y: 136, width: 600, height: 260))
    }

    func testPlacementUsesRoomierSideAboveCursor() {
        let frame = NvimMateHoverPlacement.frame(
            anchor: CGRect(x: 100, y: 100, width: 8, height: 20),
            within: CGRect(x: 0, y: 0, width: 900, height: 700),
            contentSize: CGSize(width: 600, height: 260))

        XCTAssertEqual(frame,
                       CGRect(x: 86, y: 124, width: 600, height: 260))
    }

    @MainActor
    func testMarkdownContentIsRenderedWithoutSourceMarkers() {
        let view = NvimMateHoverView(frame: .zero)
        view.setEditorFont(
            .monospacedSystemFont(ofSize: 14, weight: .regular),
            cellSize: CGSize(width: 10, height: 20))
        let state = NvimMateHoverState(
            generation: 1, content: "**Strong** and `code`",
            format: .markdown, isVisible: true)

        XCTAssertGreaterThan(view.contentSize(fitting: state).height, 0)
        view.apply(state)
        XCTAssertEqual(view.accessibilityValue() as? String,
                       "Strong and code")
    }

    @MainActor
    func testSingleLineHoverStaysCompact() {
        let view = NvimMateHoverView(frame: .zero)
        view.setEditorFont(
            .monospacedSystemFont(ofSize: 14, weight: .regular),
            cellSize: CGSize(width: 10, height: 20))
        let state = NvimMateHoverState(
            generation: 1, content: "```swift\nclass HistoryStore\n```",
            format: .markdown, isVisible: true)

        XCTAssertLessThanOrEqual(
            view.contentSize(fitting: state).height, 42)
    }

    @MainActor
    func testMarkdownPreservesSourceLineBreaksOutsideCodeFences() {
        let view = NvimMateHoverView(frame: .zero)
        view.setEditorFont(
            .monospacedSystemFont(ofSize: 14, weight: .regular),
            cellSize: CGSize(width: 10, height: 20))
        let state = NvimMateHoverState(
            generation: 1,
            content: "Summary line.\nParameters:\nvalue: The value.\n\n```swift\nlet value = 1\n```",
            format: .markdown, isVisible: true)

        _ = view.contentSize(fitting: state)
        view.apply(state)

        let rendered = view.accessibilityValue() as? String
        XCTAssertTrue(rendered?.contains(
            "Summary line.\nParameters:\nvalue: The value.") == true)
        XCTAssertTrue(rendered?.contains("let value = 1") == true)
    }

    @MainActor
    func testMarkdownUsesSystemFontForProseAndEditorFontForCode() throws {
        let view = NvimMateHoverView(frame: .zero)
        let font = try XCTUnwrap(NSFont(name: "Menlo-Regular", size: 14))
        view.setEditorFont(font, cellSize: CGSize(width: 9, height: 18))
        let state = NvimMateHoverState(
            generation: 1,
            content: "# Heading\n\n```swift\nlet value = 1\n```\n\n**Strong** and `inline`",
            format: .markdown, isVisible: true)

        _ = view.contentSize(fitting: state)
        view.apply(state)

        let scrollView = try XCTUnwrap(
            view.subviews.compactMap { $0 as? NSScrollView }.first)
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)
        let storage = try XCTUnwrap(textView.textStorage)
        let text = storage.string as NSString
        let proseFont = try XCTUnwrap(storage.attribute(
            .font, at: text.range(of: "Strong").location,
            effectiveRange: nil) as? NSFont)
        let blockCodeFont = try XCTUnwrap(storage.attribute(
            .font, at: text.range(of: "let value").location,
            effectiveRange: nil) as? NSFont)
        let inlineCodeFont = try XCTUnwrap(storage.attribute(
            .font, at: text.range(of: "inline").location,
            effectiveRange: nil) as? NSFont)

        XCTAssertEqual(proseFont.familyName, NSFont.systemFont(
            ofSize: font.pointSize).familyName)
        XCTAssertEqual(blockCodeFont.familyName, font.familyName)
        XCTAssertEqual(inlineCodeFont.familyName, font.familyName)
    }
}
