//
//  NvimMateTests
//  NvimMateCompletionTests.swift
//

import XCTest
@testable import Nvmm

final class NvimMateCompletionTests: XCTestCase {
    private func map(_ pairs: (String, MPValue)...) -> MPValue {
        .map(pairs.map { (.string($0.0), $0.1) })
    }

    private func item(label: String = "completion") -> MPValue {
        map(
            ("label", .string(label)),
            ("label_detail", .string("(value)")),
            ("label_description", .string("description")),
            ("kind", .string("Function")),
            ("source_id", .string("lsp")),
            ("source_name", .string("LSP")),
            ("deprecated", .bool(false)))
    }

    private func event(_ value: MPValue,
                       limits: RPCResourceLimits = .production) ->
        NvimMateCompletionEvent? {
        NvimMateCompletionEvent(arguments: [value], limits: limits)
    }

    func testParsesBoundedShowSnapshot() {
        let parsed = event(map(
            ("type", .string("show")),
            ("generation", .int(7)),
            ("selected", .int(0)),
            ("anchor_offset", .int(3)),
            ("items", .array([item()]))))

        XCTAssertEqual(parsed, .show(
            generation: 7,
            items: [NvimMateCompletionItem(
                label: "completion",
                labelDetail: "(value)",
                labelDescription: "description",
                kind: "Function",
                sourceID: "lsp",
                sourceName: "LSP",
                isDeprecated: false)],
            selectedIndex: 0,
            anchorOffset: 3))
    }

    func testRejectsOversizedListAndText() {
        var limits = RPCResourceLimits.production
        limits.maximumCompletionItems = 1
        limits.maximumCompletionTextBytes = 4

        XCTAssertNil(event(map(
            ("type", .string("show")),
            ("generation", .int(1)),
            ("selected", .int(-1)),
            ("items", .array([item(label: "one"), item(label: "two")]))),
            limits: limits))

        XCTAssertNil(event(map(
            ("type", .string("show")),
            ("generation", .int(1)),
            ("selected", .int(-1)),
            ("items", .array([item(label: "12345")]))),
            limits: limits))
    }

    func testRejectsMalformedEnvelopeAndSelection() {
        XCTAssertNil(NvimMateCompletionEvent(
            arguments: [], limits: .production))
        XCTAssertNil(event(map(
            ("type", .string("select")),
            ("generation", .int(2)),
            ("selected", .int(-2)))))
        XCTAssertNil(event(map(
            ("type", .string("future")),
            ("generation", .int(2)))))
    }

    func testReducerPublishesCompleteNewestState() {
        let completion = NvimMateCompletionItem(
            label: "value", labelDetail: "", labelDescription: "",
            kind: "Variable", sourceID: "lsp", sourceName: "LSP",
            isDeprecated: false)
        var model = NvimMateCompletionModel()

        XCTAssertEqual(model.apply(.show(
            generation: 1, items: [completion], selectedIndex: 4,
            anchorOffset: 6)),
            NvimMateCompletionState(
                generation: 1, items: [completion], selectedIndex: nil,
                anchorOffset: 6, isVisible: true))
        XCTAssertEqual(model.apply(.select(
            generation: 1, selectedIndex: 0))?.selectedIndex, 0)
        XCTAssertNil(model.apply(.select(
            generation: 0, selectedIndex: nil)))
        XCTAssertNil(model.apply(.select(
            generation: 1, selectedIndex: 2)))
        XCTAssertNil(model.apply(.show(
            generation: 1, items: [], selectedIndex: nil,
            anchorOffset: nil)))

        XCTAssertEqual(model.invalidate(), NvimMateCompletionState(
            generation: 1, items: [], selectedIndex: nil, anchorOffset: nil,
            isVisible: false))
        XCTAssertNil(model.invalidate())

        XCTAssertEqual(model.apply(.show(
            generation: 2, items: [completion], selectedIndex: nil,
            anchorOffset: 2))?.isVisible,
            true)

        XCTAssertEqual(model.apply(.hide(generation: 3)),
                       NvimMateCompletionState(
                        generation: 3, items: [], selectedIndex: nil,
                        anchorOffset: nil, isVisible: false))
        XCTAssertNil(model.apply(.select(
            generation: 3, selectedIndex: nil)))
        XCTAssertNil(model.apply(.hide(generation: 3)))
    }

    func testEmptyShowAdvancesGenerationButStaysHidden() {
        var model = NvimMateCompletionModel()
        XCTAssertEqual(model.apply(.show(
            generation: 3, items: [], selectedIndex: nil,
            anchorOffset: nil)),
            NvimMateCompletionState(
                generation: 3, items: [], selectedIndex: nil,
                anchorOffset: nil, isVisible: false))
    }
}
