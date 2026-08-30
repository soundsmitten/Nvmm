//
//  NvimMateTests
//  NvimMateSignatureViewTests.swift
//

import XCTest
@testable import Nvmm

final class NvimMateSignatureViewTests: XCTestCase {
    func testPrefersSignatureAboveCallSiteWhenItFits() {
        let layout = NvimMateSignaturePlacement.layout(
            anchor: CGRect(x: 100, y: 400, width: 8, height: 20),
            within: CGRect(x: 0, y: 0, width: 800, height: 600),
            itemCount: 3)

        XCTAssertEqual(layout, NvimMateSignatureLayout(
            frame: CGRect(x: 90, y: 422, width: 560, height: 80),
            visibleRows: 3))
    }

    func testMovesOppositeVisibleCompletionMenu() {
        let layout = NvimMateSignaturePlacement.layout(
            anchor: CGRect(x: 100, y: 300, width: 8, height: 20),
            within: CGRect(x: 0, y: 0, width: 800, height: 600),
            itemCount: 2,
            avoiding: CGRect(x: 80, y: 100, width: 560, height: 150))

        XCTAssertEqual(layout, NvimMateSignatureLayout(
            frame: CGRect(x: 90, y: 322, width: 560, height: 56),
            visibleRows: 2))
    }

    func testClampsWidthAndHorizontalPositionToGrid() {
        let layout = NvimMateSignaturePlacement.layout(
            anchor: CGRect(x: 290, y: 80, width: 8, height: 20),
            within: CGRect(x: 0, y: 0, width: 300, height: 180),
            itemCount: 1)

        XCTAssertEqual(layout?.frame.width, 300)
        XCTAssertEqual(layout?.frame.minX, 0)
    }

    func testRejectsEmptyState() {
        XCTAssertNil(NvimMateSignaturePlacement.layout(
            anchor: .zero,
            within: CGRect(x: 0, y: 0, width: 100, height: 100),
            itemCount: 0))
    }

    @MainActor
    func testLongSignatureUsesItsMeasuredContentWidth() {
        let view = NvimMateSignatureView(frame: .zero)
        view.setEditorFont(
            .monospacedSystemFont(ofSize: 14, weight: .regular),
            cellSize: CGSize(width: 10, height: 20))
        let state = NvimMateSignatureState(
            generation: 1,
            items: [NvimMateSignatureItem(
                label: String(repeating: "M", count: 120),
                activeParameterRange: nil)],
            activeIndex: 0, anchorOffset: nil,
            suppressesCompletion: false, isVisible: true)

        XCTAssertGreaterThan(view.metrics(fitting: state).preferredWidth, 720)
    }
}
