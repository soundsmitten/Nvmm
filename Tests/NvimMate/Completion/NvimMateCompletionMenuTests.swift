//
//  NvimMateTests
//  NvimMateCompletionMenuTests.swift
//

import XCTest
@testable import Nvmm

final class NvimMateCompletionMenuTests: XCTestCase {
    func testPlacesFullMenuBelowCaretWhenItFits() {
        let layout = NvimMateCompletionMenuPlacement.layout(
            caret: CGRect(x: 100, y: 400, width: 8, height: 20),
            within: CGRect(x: 0, y: 0, width: 800, height: 600),
            itemCount: 30)

        XCTAssertEqual(layout, NvimMateCompletionMenuLayout(
            frame: CGRect(x: 100, y: 150, width: 420, height: 248),
            visibleRows: 10))
    }

    func testPlacesMenuAboveCaretNearBottomEdge() {
        let layout = NvimMateCompletionMenuPlacement.layout(
            caret: CGRect(x: 40, y: 20, width: 8, height: 20),
            within: CGRect(x: 0, y: 0, width: 800, height: 600),
            itemCount: 3)

        XCTAssertEqual(layout, NvimMateCompletionMenuLayout(
            frame: CGRect(x: 40, y: 42, width: 420, height: 80),
            visibleRows: 3))
    }

    func testClampsMenuToTrailingEdge() {
        let layout = NvimMateCompletionMenuPlacement.layout(
            caret: CGRect(x: 760, y: 400, width: 8, height: 20),
            within: CGRect(x: 0, y: 0, width: 800, height: 600),
            itemCount: 2)

        XCTAssertEqual(layout?.frame,
                       CGRect(x: 380, y: 342, width: 420, height: 56))
    }

    func testReducesVisibleRowsToAvailableSpace() {
        let layout = NvimMateCompletionMenuPlacement.layout(
            caret: CGRect(x: 20, y: 60, width: 8, height: 20),
            within: CGRect(x: 0, y: 0, width: 300, height: 120),
            itemCount: 20)

        XCTAssertEqual(layout, NvimMateCompletionMenuLayout(
            frame: CGRect(x: 0, y: 2, width: 300, height: 56),
            visibleRows: 2))
    }

    func testRejectsEmptyListOrContainer() {
        XCTAssertNil(NvimMateCompletionMenuPlacement.layout(
            caret: .zero, within: CGRect(x: 0, y: 0, width: 100, height: 100),
            itemCount: 0))
        XCTAssertNil(NvimMateCompletionMenuPlacement.layout(
            caret: .zero, within: .zero, itemCount: 1))
    }

    func testAlignsLabelColumnWithCaretAnchorUsingIconGutter() {
        let metrics = NvimMateCompletionMenuMetrics(
            rowHeight: 40, preferredWidth: 500, horizontalPadding: 12,
            iconGutterWidth: 28)
        let layout = NvimMateCompletionMenuPlacement.layout(
            caret: CGRect(x: 140, y: 300, width: 10, height: 36),
            within: CGRect(x: 0, y: 0, width: 800, height: 600),
            itemCount: 3, metrics: metrics)

        XCTAssertEqual(layout?.frame.minX, 100)
        XCTAssertEqual(layout?.frame.height, 128)
        XCTAssertEqual(layout.map { $0.frame.minX + metrics.leadingOffset },
                       140)
    }
}
