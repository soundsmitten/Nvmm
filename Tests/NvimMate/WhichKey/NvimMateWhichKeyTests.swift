//
//  NvimMateTests
//  NvimMateWhichKeyTests.swift
//

import XCTest
@testable import Nvmm

final class NvimMateWhichKeyTests: XCTestCase {
    private func map(_ pairs: (String, MPValue)...) -> MPValue {
        .map(pairs.map { (.string($0.0), $0.1) })
    }

    private func item(
        key: String = "a", rawKey: String = "a", desc: String = "+[A]I",
        group: Bool = true
    ) -> MPValue {
        map(
            ("key", .string(key)), ("raw_key", .string(rawKey)),
            ("desc", .string(desc)), ("group", .bool(group)))
    }

    private func event(
        _ value: MPValue, limits: NvimMateWhichKeyLimits = .init()
    ) -> NvimMateWhichKeyEvent? {
        NvimMateWhichKeyEvent(arguments: [value], limits: limits)
    }

    func testParsesBoundedShowSnapshot() {
        let value = map(
            ("type", .string("show")),
            ("generation", .int(3)),
            ("items", .array([
                item(key: "a", rawKey: "a", desc: "+[A]I", group: true),
                item(
                    key: "b", rawKey: "b", desc: "Toggle Breakpoint",
                    group: false),
            ])),
            ("prefix", .array([.string("<Space>")])))

        XCTAssertEqual(event(value), .show(
            generation: 3,
            items: [
                NvimMateWhichKeyItem(
                    key: "a", rawKey: "a", desc: "+[A]I", isGroup: true),
                NvimMateWhichKeyItem(
                    key: "b", rawKey: "b", desc: "Toggle Breakpoint",
                    isGroup: false),
            ], prefix: ["<Space>"]))
    }

    func testParsesHideSnapshot() {
        let value = map(
            ("type", .string("hide")), ("generation", .int(5)))
        XCTAssertEqual(event(value), .hide(generation: 5))
    }

    func testRejectsItemMissingRequiredField() {
        let malformed: MPValue = .map([
            (.string("key"), .string("a")),
            (.string("raw_key"), .string("a")),
            (.string("group"), .bool(true)),
            // "desc" intentionally omitted.
        ])
        let value = map(
            ("type", .string("show")), ("generation", .int(1)),
            ("items", .array([malformed])), ("prefix", .array([])))
        XCTAssertNil(event(value))
    }

    func testRejectsTooManyItems() {
        var limits = NvimMateWhichKeyLimits()
        limits.maximumItems = 2
        let value = map(
            ("type", .string("show")), ("generation", .int(1)),
            ("items", .array([item(), item(), item()])),
            ("prefix", .array([])))
        XCTAssertNil(event(value, limits: limits))
    }

    func testRejectsOversizedDescription() {
        var limits = NvimMateWhichKeyLimits()
        limits.maximumTextBytes = 4
        let value = map(
            ("type", .string("show")), ("generation", .int(1)),
            ("items", .array([item(desc: "much too long")])),
            ("prefix", .array([])))
        XCTAssertNil(event(value, limits: limits))
    }

    func testReducerUsesNewestGeneration() {
        var model = NvimMateWhichKeyModel()
        let items = [NvimMateWhichKeyItem(
            key: "a", rawKey: "a", desc: "+[A]I", isGroup: true)]
        XCTAssertEqual(
            model.apply(.show(generation: 2, items: items, prefix: [])),
            NvimMateWhichKeyState(
                generation: 2, items: items, prefix: [], isVisible: true))
        XCTAssertNil(model.apply(.hide(generation: 2)))
        XCTAssertEqual(
            model.apply(.hide(generation: 3)),
            NvimMateWhichKeyState(
                generation: 3, items: [], prefix: [], isVisible: false))
    }

    func testInvalidateClearsVisibleStateWithoutBumpingGeneration() {
        var model = NvimMateWhichKeyModel()
        let items = [NvimMateWhichKeyItem(
            key: "a", rawKey: "a", desc: "+[A]I", isGroup: true)]
        _ = model.apply(.show(generation: 1, items: items, prefix: []))
        let cleared = model.invalidate()
        XCTAssertEqual(cleared?.isVisible, false)
        XCTAssertEqual(cleared?.generation, 1)
        XCTAssertNil(model.invalidate())
    }

    func testPlacementDocksToBottomCenterOfContainer() {
        let frame = NvimMateWhichKeyPlacement.frame(
            within: CGRect(x: 0, y: 0, width: 900, height: 700),
            contentSize: CGSize(width: 300, height: 200))

        XCTAssertEqual(frame,
                       CGRect(x: 300, y: 0, width: 300, height: 200))
    }

    func testPlacementClampsWidthWithinNarrowContainer() {
        let frame = NvimMateWhichKeyPlacement.frame(
            within: CGRect(x: 0, y: 0, width: 250, height: 700),
            contentSize: CGSize(width: 300, height: 200))

        XCTAssertEqual(frame,
                       CGRect(x: 0, y: 0, width: 250, height: 200))
    }

    @MainActor
    func testViewRendersItemsAndBreadcrumb() {
        let view = NvimMateWhichKeyView(frame: .zero)
        view.setEditorFont(
            .monospacedSystemFont(ofSize: 14, weight: .regular),
            cellSize: CGSize(width: 10, height: 20))
        let state = NvimMateWhichKeyState(
            generation: 1,
            items: [
                NvimMateWhichKeyItem(
                    key: "a", rawKey: "a", desc: "+[A]I", isGroup: true),
                NvimMateWhichKeyItem(
                    key: "b", rawKey: "b", desc: "Toggle Breakpoint",
                    isGroup: false),
            ], prefix: ["<Space>"], isVisible: true)

        XCTAssertGreaterThan(view.contentSize(fitting: state).height, 0)
        view.apply(state)
        XCTAssertFalse(view.isHidden)
        let accessibilityValue = view.accessibilityValue() as? String
        XCTAssertTrue(accessibilityValue?.contains("Toggle Breakpoint")
            == true)
    }

    @MainActor
    private func columnStacks(
        in view: NvimMateWhichKeyView
    ) -> [NSStackView] {
        guard let scrollView = view.subviews.compactMap({
            $0 as? NSScrollView
        }).first,
              let contentStack = scrollView.documentView as? NSStackView,
              let columnsStack = contentStack.arrangedSubviews.compactMap({
                  $0 as? NSStackView
              }).first
        else { return [] }
        return columnsStack.arrangedSubviews.compactMap { $0 as? NSStackView }
    }

    @MainActor
    func testViewWrapsIntoMultipleColumnsWhenItemsExceedRowCapacity() {
        let view = NvimMateWhichKeyView(frame: .zero)
        view.setEditorFont(
            .monospacedSystemFont(ofSize: 14, weight: .regular),
            cellSize: CGSize(width: 10, height: 20))
        let maximumRows = view.metrics.maximumRows
        let items = (0..<(maximumRows + 3)).map { index in
            NvimMateWhichKeyItem(
                key: String(index), rawKey: String(index),
                desc: "Item \(index)", isGroup: false)
        }
        let state = NvimMateWhichKeyState(
            generation: 1, items: items, prefix: [], isVisible: true)

        view.apply(state)
        let columns = columnStacks(in: view)
        XCTAssertGreaterThan(columns.count, 1)
        XCTAssertEqual(
            columns.reduce(0) { $0 + $1.arrangedSubviews.count },
            items.count)
        XCTAssertLessThanOrEqual(
            columns.map(\.arrangedSubviews.count).max() ?? 0, maximumRows)
    }

    @MainActor
    func testViewHidesWhenStateIsNotVisible() {
        let view = NvimMateWhichKeyView(frame: .zero)
        view.setEditorFont(
            .monospacedSystemFont(ofSize: 14, weight: .regular),
            cellSize: CGSize(width: 10, height: 20))
        view.apply(NvimMateWhichKeyState(
            generation: 1,
            items: [NvimMateWhichKeyItem(
                key: "a", rawKey: "a", desc: "+[A]I", isGroup: true)],
            prefix: [], isVisible: true))
        XCTAssertFalse(view.isHidden)

        view.apply(.hidden)
        XCTAssertTrue(view.isHidden)
        XCTAssertNil(view.accessibilityValue())
    }
}
