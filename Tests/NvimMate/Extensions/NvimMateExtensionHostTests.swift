//
//  NvmmTests
//  NvimMateExtensionHostTests.swift
//
//  NvimMate's use of the compile-time extension host and RPC seam.
//

import XCTest
@testable import Nvmm

final class NvimMateExtensionHostTests: XCTestCase {
    private struct TestIOError: Error {}

    @MainActor private final class Session: EditorExtensionSession {
        let started: XCTestExpectation
        private(set) var stopCount = 0

        init(started: XCTestExpectation) {
            self.started = started
        }

        func start() async throws {
            started.fulfill()
        }

        func stop() {
            stopCount += 1
        }
    }

    @MainActor private final class Factory: EditorExtensionFactory {
        let descriptor = EditorExtensionDescriptor(
            id: "test.nvimmate-extension",
            name: "Test NvimMate Extension",
            summary: "Exercises NvimMate extension integration.",
            isEnabledByDefault: true)
        let session: Session?

        init(session: Session? = nil) {
            self.session = session
        }

        func makeSession(context: EditorExtensionContext)
            -> any EditorExtensionSession {
            guard let session else {
                fatalError("Settings must not instantiate editor sessions")
            }
            return session
        }
    }

    private nonisolated final class NotificationSink: @unchecked Sendable {
        private let lock = NSLock()
        private var notification: NeovimExtensionNotification?
        let expectation: XCTestExpectation

        init(expectation: XCTestExpectation) {
            self.expectation = expectation
        }

        func receive(_ notification: NeovimExtensionNotification) {
            lock.lock()
            self.notification = notification
            lock.unlock()
            expectation.fulfill()
        }

        func received() -> NeovimExtensionNotification? {
            lock.lock()
            defer { lock.unlock() }
            return notification
        }
    }

    @MainActor
    func testDisablingExtensionStopsItsWindowSession() async {
        let started = expectation(description: "extension started")
        let session = Session(started: started)
        let factory = Factory(session: session)
        let registry = EditorExtensionRegistry(factories: [factory])
        let saved = saveAndClearDefault(for: factory.descriptor)
        defer { restoreDefault(saved, for: factory.descriptor) }

        let overlay = EditorOverlayHost(
            containerView: NSView(), snapshot: { nil }, anchor: { _ in nil })
        let host = EditorExtensionHost(
            registry: registry, overlays: overlay, orderedAction: { _ in })
        host.attach(to: NeovimProcess())

        await fulfillment(of: [started], timeout: 2)
        registry.setEnabled(false, for: factory.descriptor)
        XCTAssertEqual(session.stopCount, 1)
        host.invalidate()
        XCTAssertEqual(session.stopCount, 1)
    }

    @MainActor
    func testSettingsTogglesRegisteredNvimMateExtension() throws {
        let factory = Factory()
        let registry = EditorExtensionRegistry(factories: [factory])
        let saved = saveAndClearDefault(for: factory.descriptor)
        defer { restoreDefault(saved, for: factory.descriptor) }

        let controller = SettingsWindowController(extensionRegistry: registry)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        let button = try XCTUnwrap(descendants(of: contentView)
            .compactMap { $0 as? NSButton }
            .first { $0.identifier?.rawValue == factory.descriptor.id })

        XCTAssertEqual(button.state, .on)
        button.state = .off
        let target = try XCTUnwrap(button.target as? NSObject)
        _ = target.perform(try XCTUnwrap(button.action), with: button)
        XCTAssertFalse(registry.isEnabled(factory.descriptor))
    }

    func testExtensionNotificationsAreFilteredByExactMethod() async throws {
        try await withNvim { process in
            let (router, subscription) = await MainActor.run {
                let router = ExtensionNotificationRouter(process: process)
                let subscription = router.subscribe(named: ["nvmm_test_event"])
                return (router, subscription)
            }
            defer {
                Task { @MainActor in
                    router.invalidate()
                }
            }

            let received = expectation(description: "extension notification")
            let sink = NotificationSink(expectation: received)
            let collector = Task {
                for await notification in subscription.notifications {
                    sink.receive(notification)
                    break
                }
            }
            defer { collector.cancel() }

            let api = try await process.request("nvim_get_api_info")
            let channel = try XCTUnwrap(api.result.arrayValue?.first?.integer)
            let response = try await process.request(
                "nvim_exec_lua",
                [.string("vim.rpcnotify(..., 'ignored_event', 1); vim.rpcnotify(..., 'nvmm_test_event', 7, 'ok')"),
                 .array([.int(channel)])])
            XCTAssertFalse(response.isError)

            await fulfillment(of: [received], timeout: 2)
            XCTAssertEqual(sink.received(), NeovimExtensionNotification(
                method: "nvmm_test_event",
                arguments: [.int(7), .string("ok")]))
        }
    }

    func testStaleSessionCannotRestoreReplacementBlinkBridges() async throws {
        try await withNvim { process in
            let fixture = #"""
                _G.nvimmate_completion_bridge = {
                  owner = 'replacement', restored = false,
                  restore = function(self)
                    _G.nvimmate_completion_bridge.restored = true
                  end,
                }
                _G.nvimmate_signature_bridge = {
                  owner = 'replacement', restored = false,
                  restore = function(self)
                    _G.nvimmate_signature_bridge.restored = true
                  end,
                }
                """#
            _ = try await process.request(
                "nvim_exec_lua", [.string(fixture), .array([])])

            for lua in [NvimMateCompletionAdapter.restoreLua,
                        NvimMateSignatureAdapter.restoreLua] {
                _ = try await process.request(
                    "nvim_exec_lua",
                    [.string(lua), .array([.string("stale")])])
            }
            let stale = try await process.request(
                "nvim_exec_lua",
                [.string("return {_G.nvimmate_completion_bridge.restored, _G.nvimmate_signature_bridge.restored}"),
                 .array([])])
            XCTAssertEqual(stale.result.arrayValue,
                           [.bool(false), .bool(false)])

            for lua in [NvimMateCompletionAdapter.restoreLua,
                        NvimMateSignatureAdapter.restoreLua] {
                _ = try await process.request(
                    "nvim_exec_lua",
                    [.string(lua), .array([.string("replacement")])])
            }
            let current = try await process.request(
                "nvim_exec_lua",
                [.string("return {_G.nvimmate_completion_bridge.restored, _G.nvimmate_signature_bridge.restored}"),
                 .array([])])
            XCTAssertEqual(current.result.arrayValue,
                           [.bool(true), .bool(true)])
        }
    }

    func testSignatureAdapterSuppressesAndRestoresBlinkWindow() async throws {
        try await withNvim { process in
            let fixture = #"""
                _G.nvimmate_signature_test = { opens = 0 }
                package.loaded['blink.cmp.signature.window'] = nil
                package.preload['blink.cmp.signature.window'] = function()
                  return {
                    open_with_signature_help = function()
                      _G.nvimmate_signature_test.opens =
                        _G.nvimmate_signature_test.opens + 1
                    end,
                    close = function() end,
                  }
                end
                """#
            _ = try await process.request(
                "nvim_exec_lua", [.string(fixture), .array([])])

            let owner = "signature-test"
            let setup = try await process.request(
                "nvim_exec_lua", [
                    .string(NvimMateSignatureAdapter.setupLua),
                    .array([.string(owner)]),
                ])
            XCTAssertFalse(setup.isError)

            let open = #"""
                local window = require('blink.cmp.signature.window')
                window.open_with_signature_help(
                  { line = 'call(', cursor = { 1, 5 } },
                  { signatures = { { label = 'call(value: Int)' } } })
                return _G.nvimmate_signature_test.opens
                """#
            let suppressed = try await process.request(
                "nvim_exec_lua", [.string(open), .array([])])
            XCTAssertEqual(suppressed.result, .int(0))

            let restore = try await process.request(
                "nvim_exec_lua", [
                    .string(NvimMateSignatureAdapter.restoreLua),
                    .array([.string(owner)]),
                ])
            XCTAssertFalse(restore.isError)
            let restored = try await process.request(
                "nvim_exec_lua", [
                    .string("return _G.nvimmate_signature_test.opens"),
                    .array([]),
                ])
            XCTAssertEqual(restored.result, .int(1))
        }
    }

    func testHoverAdapterInterceptsOnlyResolvedHoverPreview() async throws {
        try await withNvim { process in
            let fixture = #"""
                _G.nvimmate_hover_test = { opens = 0 }
                vim.lsp.util.open_floating_preview = function()
                  _G.nvimmate_hover_test.opens =
                    _G.nvimmate_hover_test.opens + 1
                  return 1, 1
                end
                """#
            _ = try await process.request(
                "nvim_exec_lua", [.string(fixture), .array([])])

            let owner = "hover-test"
            let setup = try await process.request(
                "nvim_exec_lua", [
                    .string(NvimMateHoverAdapter.setupLua),
                    .array([.string(owner)]),
                ])
            XCTAssertFalse(setup.isError)

            let preview = #"""
                vim.lsp.util.open_floating_preview(
                  { '# Symbol', '', '**Useful** documentation.' },
                  'markdown', { focus_id = 'textDocument/hover' })
                local hover = _G.nvimmate_hover_bridge.last
                local generation = _G.nvimmate_hover_bridge.generation
                vim.lsp.util.open_floating_preview(
                  { 'signature' }, 'markdown',
                  { focus_id = 'textDocument/signatureHelp' })
                return {
                  _G.nvimmate_hover_test.opens,
                  generation,
                  hover.contents[1],
                  _G.nvimmate_hover_bridge.visible,
                }
                """#
            let intercepted = try await process.request(
                "nvim_exec_lua", [.string(preview), .array([])])
            XCTAssertEqual(intercepted.result.arrayValue, [
                .int(2), .int(1), .string("# Symbol"), .bool(true),
            ])

            let restore = try await process.request(
                "nvim_exec_lua", [
                    .string(NvimMateHoverAdapter.restoreLua),
                    .array([.string(owner)]),
                ])
            XCTAssertFalse(restore.isError)
            let restored = try await process.request(
                "nvim_exec_lua", [
                    .string("return _G.nvimmate_hover_test.opens"),
                    .array([]),
                ])
            XCTAssertEqual(restored.result, .int(3))
        }
    }

    @MainActor private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    @MainActor private func saveAndClearDefault(
        for descriptor: EditorExtensionDescriptor
    ) -> Any? {
        let defaults = UserDefaults.standard
        let key = defaultsKey(for: descriptor)
        let saved = defaults.object(forKey: key)
        defaults.removeObject(forKey: key)
        return saved
    }

    @MainActor private func restoreDefault(
        _ value: Any?, for descriptor: EditorExtensionDescriptor
    ) {
        UserDefaults.standard.set(value, forKey: defaultsKey(for: descriptor))
    }

    private nonisolated func defaultsKey(
        for descriptor: EditorExtensionDescriptor
    ) -> String {
        "NVExtension.\(descriptor.id).enabled"
    }

    private func withNvim(
        _ body: (NeovimProcess) async throws -> Void
    ) async throws {
        guard let nvim = await MainActor.run(body: {
            NeovimBundle.executableURL
        }) else {
            throw XCTSkip("bundled nvim executable not available")
        }
        let state = FileManager.default.temporaryDirectory
            .appendingPathComponent("nvmm-state-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: state) }
        let process = NeovimProcess()
        try await process.spawn(
            path: nvim.path,
            argv: [nvim.path, "--embed", "-n", "-u", "NONE", "-i", "NONE"],
            env: ["XDG_STATE_HOME=\(state.path)"])
        do {
            try await body(process)
        } catch {
            await process.disconnect()
            _ = await process.terminateChild()
            throw error
        }
        await process.disconnect()
        _ = await process.terminateChild()
    }
}
