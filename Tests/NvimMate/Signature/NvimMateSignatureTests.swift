//
//  NvimMateTests
//  NvimMateSignatureTests.swift
//

import XCTest
@testable import Nvmm

final class NvimMateSignatureTests: XCTestCase {
    private func map(_ pairs: (String, MPValue)...) -> MPValue {
        .map(pairs.map { (.string($0.0), $0.1) })
    }

    private func item(
        label: String = "init(exactly: Double)", start: Int = 5, end: Int = 12
    ) -> MPValue {
        map(
            ("label", .string(label)),
            ("parameter_start", .int(MPInteger(start))),
            ("parameter_end", .int(MPInteger(end))))
    }

    private func event(
        _ value: MPValue, limits: RPCResourceLimits = .production
    ) -> NvimMateSignatureEvent? {
        NvimMateSignatureEvent(arguments: [value], limits: limits)
    }

    func testParsesBoundedSignatureSnapshot() {
        let parsed = event(map(
            ("type", .string("show")),
            ("generation", .int(4)),
            ("active", .int(0)),
            ("anchor_offset", .int(1)),
            ("suppress_completion", .bool(true)),
            ("items", .array([
                item(),
                item(label: "init(_ source: Float)", start: -1, end: -1),
            ]))))

        XCTAssertEqual(parsed, .show(
            generation: 4,
            items: [
                NvimMateSignatureItem(
                    label: "init(exactly: Double)",
                    activeParameterRange: 5..<12),
                NvimMateSignatureItem(
                    label: "init(_ source: Float)",
                    activeParameterRange: nil),
            ],
            activeIndex: 0,
            anchorOffset: 1,
            suppressesCompletion: true))
    }

    func testRejectsInvalidIndicesRangesAndBounds() {
        XCTAssertNil(event(map(
            ("type", .string("show")),
            ("generation", .int(1)),
            ("active", .int(2)),
            ("anchor_offset", .int(1)),
            ("items", .array([item()])))))

        XCTAssertNil(event(map(
            ("type", .string("show")),
            ("generation", .int(1)),
            ("active", .int(0)),
            ("anchor_offset", .int(1)),
            ("items", .array([
                item(label: "f(é)", start: 3, end: 4),
            ])))))

        var limits = RPCResourceLimits.production
        limits.maximumSignatureItems = 1
        limits.maximumSignatureTextBytes = 4
        XCTAssertNil(event(map(
            ("type", .string("show")),
            ("generation", .int(1)),
            ("active", .int(0)),
            ("anchor_offset", .int(1)),
            ("items", .array([item(), item()]))), limits: limits))
        XCTAssertNil(event(map(
            ("type", .string("show")),
            ("generation", .int(1)),
            ("active", .int(0)),
            ("anchor_offset", .int(1)),
            ("items", .array([
                item(label: "12345", start: -1, end: -1),
            ]))), limits: limits))
    }

    func testReducerUsesNewestCompleteGeneration() {
        let item = NvimMateSignatureItem(
            label: "call(value: Int)", activeParameterRange: 5..<15)
        var model = NvimMateSignatureModel()

        XCTAssertEqual(model.apply(.show(
            generation: 2, items: [item], activeIndex: 0,
            anchorOffset: 1,
            suppressesCompletion: true)), NvimMateSignatureState(
                generation: 2, items: [item], activeIndex: 0,
                anchorOffset: 1, suppressesCompletion: true,
                isVisible: true))
        XCTAssertNil(model.apply(.show(
            generation: 2, items: [item], activeIndex: 0,
            anchorOffset: 1, suppressesCompletion: true)))
        XCTAssertEqual(model.apply(.hide(generation: 3)),
                       NvimMateSignatureState(
                        generation: 3, items: [], activeIndex: nil,
                        anchorOffset: nil, suppressesCompletion: false,
                        isVisible: false))
        XCTAssertNil(model.apply(.hide(generation: 3)))
    }

    func testInvalidateHidesVisibleState() {
        let item = NvimMateSignatureItem(
            label: "call()", activeParameterRange: nil)
        var model = NvimMateSignatureModel()
        _ = model.apply(.show(
            generation: 1, items: [item], activeIndex: 0,
            anchorOffset: nil, suppressesCompletion: false))

        XCTAssertEqual(model.invalidate(), NvimMateSignatureState(
            generation: 1, items: [], activeIndex: nil, anchorOffset: nil,
            suppressesCompletion: false, isVisible: false))
        XCTAssertNil(model.invalidate())
    }
}
