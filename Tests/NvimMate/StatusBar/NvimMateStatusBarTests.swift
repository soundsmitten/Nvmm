//
//  NvimMateTests
//  NvimMateStatusBarTests.swift
//

import XCTest
@testable import Nvmm

final class NvimMateStatusBarTests: XCTestCase {
    private func map(_ pairs: (String, MPValue)...) -> MPValue {
        .map(pairs.map { (.string($0.0), $0.1) })
    }

    private func pane(
        mode: String = "n", fileName: String = "MainView.swift",
        line: Int = 17
    ) -> MPValue {
        map(
            ("winid", .int(42)), ("row", .int(10)),
            ("screen_column", .int(4)), ("width", .int(60)),
            ("current", .bool(true)),
            ("mode", .string(mode)),
            ("file_name", .string(fileName)),
            ("modified", .bool(true)),
            ("readonly", .bool(false)),
            ("branch", .string("main")),
            ("errors", .int(2)),
            ("warnings", .int(1)),
            ("information", .int(0)),
            ("hints", .int(3)),
            ("lsp_clients", .array([.string("sourcekit")])),
            ("line", .int(MPInteger(line))),
            ("column", .int(9)),
            ("line_count", .int(120)))
    }

    private func update(
        generation: Int = 1, fileName: String = "MainView.swift",
        line: Int = 17
    ) -> MPValue {
        map(
            ("type", .string("update")),
            ("generation", .int(MPInteger(generation))),
            ("windows", .array([pane(fileName: fileName, line: line)])),
            ("occlusions", .array([])))
    }

    func testParsesBoundedStatusSnapshot() {
        let event = NvimMateStatusBarEvent(
            arguments: [update()], limits: .init())

        XCTAssertEqual(event, .update(NvimMateStatusBarSnapshot(
            generation: 1, panes: [NvimMateStatusBarPaneState(
                windowID: 42, row: 10, column: 4, width: 60,
                isCurrent: true, status: NvimMateStatusBarState(
                    generation: 1, mode: .normal,
                    fileName: "MainView.swift", isModified: true,
                    isReadOnly: false, branch: "main",
                    diagnostics: .init(
                        errors: 2, warnings: 1,
                        information: 0, hints: 3),
                    lspClients: ["sourcekit"], line: 17, column: 9,
                    lineCount: 120, isVisible: true))], occlusions: [],
            isVisible: true)))
    }

    func testRejectsInvalidCountsAndOversizedText() {
        var limits = NvimMateStatusBarLimits()
        limits.maximumTextBytes = 4
        XCTAssertNil(NvimMateStatusBarEvent(
            arguments: [update(fileName: "12345")], limits: limits))

        XCTAssertNil(NvimMateStatusBarEvent(
            arguments: [update(line: 0)], limits: .init()))
    }

    func testModeFamiliesUseStableNativeLabels() {
        XCTAssertEqual(NvimMateEditorMode(rawValue: "n").label, "NORMAL")
        XCTAssertEqual(NvimMateEditorMode(rawValue: "niI").label, "NORMAL")
        XCTAssertEqual(NvimMateEditorMode(rawValue: "i").label, "INSERT")
        XCTAssertEqual(NvimMateEditorMode(rawValue: "V").label, "VISUAL")
        XCTAssertEqual(NvimMateEditorMode(rawValue: "R").label, "REPLACE")
        XCTAssertEqual(NvimMateEditorMode(rawValue: "t").label, "TERMINAL")
    }

    func testReducerRejectsStaleStatus() {
        var model = NvimMateStatusBarModel()
        let first = NvimMateStatusBarSnapshot(
            generation: 2, panes: [], occlusions: [], isVisible: true)
        XCTAssertEqual(model.apply(.update(first)), first)
        XCTAssertNil(model.apply(.hide(generation: 2)))
        XCTAssertFalse(try XCTUnwrap(
            model.apply(.hide(generation: 3))).isVisible)
    }

    func testSplitFrameUsesTopOriginGridCoordinates() throws {
        let event = try XCTUnwrap(NvimMateStatusBarEvent(
            arguments: [update()], limits: .init()))
        guard case .update(let snapshot) = event else {
            return XCTFail("Expected update")
        }
        let pane = try XCTUnwrap(snapshot.panes.first)
        XCTAssertEqual(NvimMateStatusBarGeometry.frame(
            for: pane,
            editorBounds: CGRect(x: 5, y: 7, width: 800, height: 480),
            cellSize: CGSize(width: 10, height: 20)),
            CGRect(x: 45, y: 267, width: 600, height: 20))
    }

    func testFloatOcclusionIntersectsOnlyCoveredStatusRows() throws {
        let event = try XCTUnwrap(NvimMateStatusBarEvent(
            arguments: [update()], limits: .init()))
        guard case .update(let snapshot) = event else {
            return XCTFail("Expected update")
        }
        let pane = try XCTUnwrap(snapshot.panes.first)
        XCTAssertTrue(NvimMateStatusBarOcclusion(
            row: 8, column: 20, width: 20, height: 3).intersects(pane))
        XCTAssertFalse(NvimMateStatusBarOcclusion(
            row: 7, column: 20, width: 20, height: 3).intersects(pane))
        XCTAssertFalse(NvimMateStatusBarOcclusion(
            row: 8, column: 80, width: 10, height: 3).intersects(pane))
    }

    @MainActor
    func testNativeViewSummarizesVisibleState() {
        let view = NvimMateStatusBarView(frame: .zero)
        view.setEditorMetrics(
            cellSize: CGSize(width: 10, height: 20), isActive: true,
            interfaceSize: .automatic)
        view.apply(NvimMateStatusBarState(
            generation: 1, mode: .insert, fileName: "MainView.swift",
            isModified: true, isReadOnly: false, branch: "feature",
            diagnostics: .init(
                errors: 1, warnings: 2, information: 0, hints: 0),
            lspClients: ["sourcekit"], line: 12, column: 4,
            lineCount: 80, isVisible: true))

        XCTAssertFalse(view.isHidden)
        let value = view.accessibilityValue() as? String
        XCTAssertTrue(value?.contains("INSERT, MainView.swift, Modified") == true)
        XCTAssertTrue(value?.contains("Branch feature") == true)
        XCTAssertTrue(value?.contains("Line 12, column 4") == true)
        XCTAssertEqual(view.preferredHeight, 26)

        view.setEditorMetrics(
            cellSize: CGSize(width: 10, height: 40), isActive: true,
            interfaceSize: .compact)
        XCTAssertEqual(view.preferredHeight, 26)
        view.setEditorMetrics(
            cellSize: CGSize(width: 10, height: 20), isActive: true,
            interfaceSize: .comfortable)
        XCTAssertEqual(view.preferredHeight, 34)
    }

    @MainActor
    func testModeIndicatorOnlyShowsOnTheActiveBar() {
        let view = NvimMateStatusBarView(frame: .zero)
        let status = NvimMateStatusBarState(
            generation: 1, mode: .insert, fileName: "MainView.swift",
            isModified: false, isReadOnly: false, branch: "",
            diagnostics: .init(
                errors: 0, warnings: 0, information: 0, hints: 0),
            lspClients: [], line: 1, column: 1, lineCount: 10,
            isVisible: true)

        view.setEditorMetrics(
            cellSize: CGSize(width: 10, height: 20), isActive: false,
            interfaceSize: .automatic)
        view.apply(status)
        XCTAssertFalse(view.isModeIndicatorVisible)
        XCTAssertFalse(
            (view.accessibilityValue() as? String)?.contains("INSERT")
                ?? true)

        view.setEditorMetrics(
            cellSize: CGSize(width: 10, height: 20), isActive: true,
            interfaceSize: .automatic)
        view.apply(status)
        XCTAssertTrue(view.isModeIndicatorVisible)
        XCTAssertTrue(
            (view.accessibilityValue() as? String)?.contains("INSERT")
                ?? false)
    }
}
