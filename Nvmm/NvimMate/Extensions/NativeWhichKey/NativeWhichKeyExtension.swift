//
//  NvimMate
//  NativeWhichKeyExtension.swift
//
//  Compiled extension that presents which-key.nvim's resolved key hints in
//  native AppKit UI.
//

import Cocoa
import os

@MainActor final class NativeWhichKeyExtension: EditorExtensionFactory {
    let descriptor = EditorExtensionDescriptor(
        id: "com.nvimmate.native-whichkey",
        name: String(localized: "Native Which-Key"),
        summary: String(localized:
            "Renders which-key.nvim's resolved key hints with native AppKit UI."),
        isEnabledByDefault: true)

    func makeSession(context: EditorExtensionContext)
        -> any EditorExtensionSession {
        NativeWhichKeySession(context: context)
    }
}

@MainActor private final class NativeWhichKeySession: EditorExtensionSession {
    private struct SetupError: Error {}

    private static let method = "nvimmate_whichkey"
    private let context: EditorExtensionContext
    private let owner = UUID().uuidString
    private let whichKeyView = NvimMateWhichKeyView(frame: .zero)
    private var model = NvimMateWhichKeyModel()
    private var state = NvimMateWhichKeyState.hidden
    private var subscription: NeovimExtensionNotificationSubscription?
    private var notificationTask: Task<Void, Never>?
    private var isStarted = false

    init(context: EditorExtensionContext) {
        self.context = context
    }

    func start() async throws {
        guard !isStarted else { return }
        isStarted = true
        context.overlays.mount(whichKeyView)

        let subscription = await context.neovim.notifications(named: [
            Self.method,
        ])
        guard isStarted, !Task.isCancelled else {
            context.neovim.unsubscribe(subscription)
            throw CancellationError()
        }
        self.subscription = subscription
        notificationTask = Task { [weak self] in
            for await notification in subscription.notifications {
                guard !Task.isCancelled else { return }
                self?.apply(notification)
            }
        }

        let response = try await context.neovim.request("nvim_exec_lua", [
            .string(NvimMateWhichKeyAdapter.setupLua),
            .array([.string(owner)]),
        ])
        try Task.checkCancellation()
        guard isStarted else { throw CancellationError() }
        if response.isError {
            Log.rpc.error(
                "NvimMate native which-key setup was rejected by Neovim")
            throw SetupError()
        }
        editorDidUpdate()
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        notificationTask?.cancel()
        notificationTask = nil
        if let subscription {
            context.neovim.unsubscribe(subscription)
            self.subscription = nil
        }
        whichKeyView.apply(.hidden)
        context.overlays.unmount(whichKeyView)
        state = .hidden
        context.neovim.notifyInInputOrder("nvim_exec_lua", [
            .string(NvimMateWhichKeyAdapter.restoreLua),
            .array([.string(owner)]),
        ])
    }

    func editorDidUpdate() {
        guard isStarted, let snapshot = context.overlays.snapshot else {
            whichKeyView.isHidden = true
            return
        }
        whichKeyView.setEditorFont(snapshot.font, cellSize: snapshot.cellSize)
        layout()
    }

    private func apply(_ notification: NeovimExtensionNotification) {
        guard notification.method == Self.method,
              let event = NvimMateWhichKeyEvent(
                arguments: notification.arguments,
                limits: NvimMateWhichKeyLimits()),
              let next = model.apply(event)
        else { return }
        state = next
        guard next.isVisible else {
            whichKeyView.apply(next)
            return
        }
        layout()
    }

    private func layout() {
        guard state.isVisible, let snapshot = context.overlays.snapshot,
              snapshot.isActive
        else {
            whichKeyView.isHidden = true
            return
        }
        let contentSize = whichKeyView.contentSize(fitting: state)
        guard let frame = NvimMateWhichKeyPlacement.frame(
            within: snapshot.editorBounds, contentSize: contentSize,
            metrics: whichKeyView.metrics)
        else {
            whichKeyView.isHidden = true
            return
        }
        whichKeyView.frame = frame
        whichKeyView.apply(state)
    }
}
