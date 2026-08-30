//
//  NvimMate
//  BlinkCompletionExtension.swift
//
//  Compiled extension that adapts Blink state to provider-neutral native UI.
//

import Cocoa
import os

@MainActor final class BlinkCompletionExtension: EditorExtensionFactory {
    let descriptor = EditorExtensionDescriptor(
        id: "com.nvimmate.blink-completion",
        name: String(localized: "Blink Completion"),
        summary: String(localized:
            "Presents Blink completion and signature help with native AppKit UI."),
        isEnabledByDefault: true)

    func makeSession(context: EditorExtensionContext)
        -> any EditorExtensionSession {
        BlinkCompletionSession(context: context)
    }
}

@MainActor enum CompiledEditorExtensions {
    static var factories: [any EditorExtensionFactory] {
        [BlinkCompletionExtension()]
    }
}

@MainActor private final class BlinkCompletionSession: EditorExtensionSession {
    private struct SetupError: Error {
        let name: String
    }

    private static let completionMethod = "nvimmate_completion"
    private static let signatureMethod = "nvimmate_signature"

    private let context: EditorExtensionContext
    private let owner = UUID().uuidString
    private let completionMenu = NvimMateCompletionMenuView(frame: .zero)
    private let signatureHelp = NvimMateSignatureView(frame: .zero)
    private var completionModel = NvimMateCompletionModel()
    private var signatureModel = NvimMateSignatureModel()
    private var completionState = NvimMateCompletionState.hidden
    private var signatureState = NvimMateSignatureState.hidden
    private var completionAnchorRect: CGRect?
    private var signatureAnchorRect: CGRect?
    private var subscription: NeovimExtensionNotificationSubscription?
    private var notificationTask: Task<Void, Never>?
    private var isStarted = false

    init(context: EditorExtensionContext) {
        self.context = context
    }

    func start() async throws {
        guard !isStarted else { return }
        isStarted = true

        context.overlays.mount(completionMenu)
        context.overlays.mount(signatureHelp)
        completionMenu.onSelect = { [weak self] generation, index in
            self?.perform(
                NvimMateCompletionAdapter.selectLua,
                generation: generation, index: index)
        }
        completionMenu.onAccept = { [weak self] generation, index in
            self?.perform(
                NvimMateCompletionAdapter.acceptLua,
                generation: generation, index: index)
        }
        signatureHelp.onSelect = { [weak self] generation, index in
            self?.perform(
                NvimMateSignatureAdapter.selectLua,
                generation: generation, index: index)
        }

        let subscription = await context.neovim.notifications(named: [
            Self.completionMethod, Self.signatureMethod,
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

        let api = try await context.neovim.request("nvim_get_api_info")
        try ensureActive()
        let channel: MPValue
        if let value = api.result.arrayValue?.first?.integer,
           value.signed > 0 {
            channel = .int(value)
        } else {
            channel = .null
        }

        try await install(
            NvimMateCompletionAdapter.setupLua,
            arguments: [channel, .string(owner)],
            name: "completion")
        try ensureActive()
        try await install(
            NvimMateSignatureAdapter.setupLua,
            arguments: [.string(owner)],
            name: "signature help")
        try ensureActive()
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

        signatureHelp.apply(.hidden, maximumVisibleRows: 1)
        completionMenu.apply(.hidden, maximumVisibleRows: 1)
        context.overlays.unmount(signatureHelp)
        context.overlays.unmount(completionMenu)
        completionState = .hidden
        signatureState = .hidden
        completionAnchorRect = nil
        signatureAnchorRect = nil

        // Restore wrappers in reverse installation order. These are ordered
        // with editor input so disabling cannot race a click already emitted
        // by the native surface.
        context.neovim.notifyInInputOrder("nvim_exec_lua", [
            .string(NvimMateSignatureAdapter.restoreLua),
            .array([.string(owner)]),
        ])
        context.neovim.notifyInInputOrder("nvim_exec_lua", [
            .string(NvimMateCompletionAdapter.restoreLua),
            .array([.string(owner)]),
        ])
    }

    func editorDidUpdate() {
        guard isStarted, let snapshot = context.overlays.snapshot else {
            completionMenu.isHidden = true
            signatureHelp.isHidden = true
            return
        }
        completionMenu.setEditorFont(snapshot.font, cellSize: snapshot.cellSize)
        signatureHelp.setEditorFont(snapshot.font, cellSize: snapshot.cellSize)
        layoutCompletion()
        layoutSignature()
    }

    private func install(_ lua: String, arguments: [MPValue], name: String)
        async throws {
        let response = try await context.neovim.request(
            "nvim_exec_lua", [.string(lua), .array(arguments)])
        if response.isError {
            Log.rpc.error(
                "NvimMate Blink \(name, privacy: .public) setup was rejected by Neovim")
            throw SetupError(name: name)
        }
    }

    private func ensureActive() throws {
        try Task.checkCancellation()
        guard isStarted else { throw CancellationError() }
    }

    private func perform(_ lua: String, generation: UInt64, index: Int) {
        guard index >= 0 else { return }
        context.neovim.notifyInInputOrder("nvim_exec_lua", [
            .string(lua),
            .array([.string(owner), .int(MPInteger(generation)),
                    .int(MPInteger(index))]),
        ])
    }

    private func apply(_ notification: NeovimExtensionNotification) {
        switch notification.method {
        case Self.completionMethod:
            guard let event = NvimMateCompletionEvent(
                arguments: notification.arguments,
                limits: NvimMateCompletionLimits()),
                  let state = completionModel.apply(event) else { return }
            applyCompletion(state)
        case Self.signatureMethod:
            guard let event = NvimMateSignatureEvent(
                arguments: notification.arguments,
                limits: NvimMateSignatureLimits()),
                  let state = signatureModel.apply(event) else { return }
            applySignature(state)
        default:
            break
        }
    }

    private func applyCompletion(_ state: NvimMateCompletionState) {
        let beginsGeneration = state.isVisible
            && state.generation != completionState.generation
        if beginsGeneration {
            completionAnchorRect = context.overlays.anchorRect(
                for: state.anchorOffset.map(EditorAnchor.cellsBeforeCursor)
                    ?? .cursor)
        }
        completionState = state
        guard state.isVisible, !state.items.isEmpty else {
            completionAnchorRect = nil
            completionMenu.apply(state, maximumVisibleRows: 1)
            layoutSignature()
            return
        }
        layoutCompletion()
        layoutSignature()
    }

    private func layoutCompletion() {
        guard completionState.isVisible,
              !completionState.items.isEmpty,
              !signatureState.suppressesCompletion,
              let snapshot = context.overlays.snapshot,
              snapshot.isActive,
              let anchor = completionAnchorRect else {
            completionMenu.isHidden = true
            return
        }

        let metrics = completionMenu.metrics(fitting: completionState)
        guard let layout = NvimMateCompletionMenuPlacement.layout(
            caret: anchor, within: snapshot.editorBounds,
            itemCount: completionState.items.count, metrics: metrics),
              layout.frame.width > 0, layout.frame.height > 0 else {
            completionMenu.isHidden = true
            return
        }
        completionMenu.frame = layout.frame
        completionMenu.apply(
            completionState, maximumVisibleRows: layout.visibleRows)
    }

    private func applySignature(_ state: NvimMateSignatureState) {
        let updatesAnchor = state.isVisible
            && (!signatureState.isVisible
                || state.anchorOffset != signatureState.anchorOffset)
        if updatesAnchor {
            signatureAnchorRect = context.overlays.anchorRect(
                for: state.anchorOffset.map(EditorAnchor.cellsBeforeCursor)
                    ?? .cursor)
        }
        signatureState = state
        layoutCompletion()
        guard state.isVisible, !state.items.isEmpty else {
            signatureAnchorRect = nil
            signatureHelp.apply(state, maximumVisibleRows: 1)
            return
        }
        layoutSignature()
    }

    private func layoutSignature() {
        guard signatureState.isVisible,
              !signatureState.items.isEmpty,
              let snapshot = context.overlays.snapshot,
              snapshot.isActive,
              let anchor = signatureAnchorRect else {
            signatureHelp.isHidden = true
            return
        }

        let avoidFrame = completionMenu.isHidden ? nil : completionMenu.frame
        let metrics = signatureHelp.metrics(fitting: signatureState)
        guard let layout = NvimMateSignaturePlacement.layout(
            anchor: anchor, within: snapshot.editorBounds,
            itemCount: signatureState.items.count, metrics: metrics,
            avoiding: avoidFrame),
              layout.frame.width > 0, layout.frame.height > 0 else {
            signatureHelp.isHidden = true
            return
        }
        signatureHelp.frame = layout.frame
        signatureHelp.apply(
            signatureState, maximumVisibleRows: layout.visibleRows)
    }
}
