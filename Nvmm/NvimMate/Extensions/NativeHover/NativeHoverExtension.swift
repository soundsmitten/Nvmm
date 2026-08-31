//
//  NvimMate
//  NativeHoverExtension.swift
//
//  Compiled extension that presents resolved Neovim hover Markdown in AppKit.
//

import Cocoa
import os

@MainActor final class NativeHoverExtension: EditorExtensionFactory {
    let descriptor = EditorExtensionDescriptor(
        id: "com.nvimmate.native-hover",
        name: String(localized: "Native Hover"),
        summary: String(localized:
            "Renders Neovim LSP hover documentation with native AppKit UI."),
        isEnabledByDefault: true)

    func makeSession(context: EditorExtensionContext)
        -> any EditorExtensionSession {
        NativeHoverSession(context: context)
    }
}

@MainActor private final class NativeHoverSession: EditorExtensionSession {
    private struct SetupError: Error {}

    private static let method = "nvimmate_hover"
    private let context: EditorExtensionContext
    private let owner = UUID().uuidString
    private let hoverView = NvimMateHoverView(frame: .zero)
    private var model = NvimMateHoverModel()
    private var state = NvimMateHoverState.hidden
    private var anchorRect: CGRect?
    private var subscription: NeovimExtensionNotificationSubscription?
    private var notificationTask: Task<Void, Never>?
    private var isStarted = false

    init(context: EditorExtensionContext) {
        self.context = context
    }

    func start() async throws {
        guard !isStarted else { return }
        isStarted = true
        context.overlays.mount(hoverView)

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
            .string(NvimMateHoverAdapter.setupLua),
            .array([.string(owner)]),
        ])
        try Task.checkCancellation()
        guard isStarted else { throw CancellationError() }
        if response.isError {
            Log.rpc.error(
                "NvimMate native hover setup was rejected by Neovim")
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
        hoverView.apply(.hidden)
        context.overlays.unmount(hoverView)
        state = .hidden
        anchorRect = nil
        context.neovim.notifyInInputOrder("nvim_exec_lua", [
            .string(NvimMateHoverAdapter.restoreLua),
            .array([.string(owner)]),
        ])
    }

    func editorDidUpdate() {
        guard isStarted, let snapshot = context.overlays.snapshot else {
            hoverView.isHidden = true
            return
        }
        hoverView.setEditorFont(snapshot.font, cellSize: snapshot.cellSize)
        layout()
    }

    private func apply(_ notification: NeovimExtensionNotification) {
        guard notification.method == Self.method,
              let event = NvimMateHoverEvent(
                arguments: notification.arguments,
                limits: NvimMateHoverLimits()),
              let next = model.apply(event) else { return }
        let beginsGeneration = next.isVisible
            && next.generation != state.generation
        if beginsGeneration {
            anchorRect = context.overlays.anchorRect(for: .cursor)
        }
        state = next
        guard next.isVisible else {
            anchorRect = nil
            hoverView.apply(next)
            return
        }
        layout()
    }

    private func layout() {
        guard state.isVisible,
              let snapshot = context.overlays.snapshot,
              snapshot.isActive,
              let anchorRect else {
            hoverView.isHidden = true
            return
        }
        let contentSize = hoverView.contentSize(fitting: state)
        guard let frame = NvimMateHoverPlacement.frame(
            anchor: anchorRect, within: snapshot.editorBounds,
            contentSize: contentSize, metrics: hoverView.metrics) else {
            hoverView.isHidden = true
            return
        }
        hoverView.frame = frame
        hoverView.apply(state)
    }
}
