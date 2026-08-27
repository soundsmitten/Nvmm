//
//  NvimMateTests
//  NvimMateListViewportTests.swift
//

import XCTest
@testable import Nvmm

final class NvimMateListViewportTests: XCTestCase {
    func testScrollsWithinBoundsAndReportsFraction() {
        var viewport = NvimMateListViewport()
        viewport.update(itemCount: 20, visibleCount: 5)

        XCTAssertTrue(viewport.scroll(by: 3))
        XCTAssertEqual(viewport.firstIndex, 3)
        XCTAssertEqual(viewport.fraction, 0.2, accuracy: 0.0001)
        XCTAssertTrue(viewport.scroll(by: 100))
        XCTAssertEqual(viewport.firstIndex, 15)
        XCTAssertFalse(viewport.scroll(by: 1))
        XCTAssertEqual(viewport.knobProportion, 0.25, accuracy: 0.0001)
    }

    func testRevealAndFractionStayBounded() {
        var viewport = NvimMateListViewport()
        viewport.update(itemCount: 12, visibleCount: 4)
        viewport.reveal(9)
        XCTAssertEqual(viewport.firstIndex, 6)

        viewport.setFraction(-1)
        XCTAssertEqual(viewport.firstIndex, 0)
        viewport.setFraction(2)
        XCTAssertEqual(viewport.firstIndex, 8)
    }

    func testMapsPaddedRowsToItemIndices() {
        var viewport = NvimMateListViewport()
        viewport.update(itemCount: 10, visibleCount: 3)
        _ = viewport.scroll(by: 4)

        XCTAssertNil(viewport.itemIndex(
            atY: 3, rowHeight: 20, verticalPadding: 8))
        XCTAssertEqual(viewport.itemIndex(
            atY: 4, rowHeight: 20, verticalPadding: 8), 4)
        XCTAssertEqual(viewport.itemIndex(
            atY: 44, rowHeight: 20, verticalPadding: 8), 6)
        XCTAssertNil(viewport.itemIndex(
            atY: 64, rowHeight: 20, verticalPadding: 8))
    }
}
