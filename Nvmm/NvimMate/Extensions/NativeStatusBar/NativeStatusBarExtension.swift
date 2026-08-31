//
//  NvimMate
//  NativeStatusBarExtension.swift
//
//  Compiled extension that projects Neovim state into window chrome.
//

import Cocoa
import os

@MainActor final class NativeStatusBarExtension: EditorExtensionFactory {
    let descriptor = EditorExtensionDescriptor(
        id: "com.nvimmate.native-statusbar",
        name: String(localized: "Native Status Bar"),
        summary: String(localized:
            "Shows editor, diagnostics, Git, and LSP state in window chrome."),
        isEnabledByDefault: true)

    func makeSession(context: EditorExtensionContext)
        -> any EditorExtensionSession {
        NativeStatusBarSession(context: context)
    }

    func makeSettingsView(settingsDidChange: @escaping () -> Void) -> NSView? {
        NvimMateStatusBarSettingsView(settingsDidChange: settingsDidChange)
    }
}

@MainActor private final class NvimMateStatusBarSettingsView: NSStackView {
    private let settingsDidChange: () -> Void

    init(settingsDidChange: @escaping () -> Void) {
        self.settingsDidChange = settingsDidChange
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .firstBaseline
        spacing = 8

        let label = NSTextField(labelWithString:
            String(localized: "Status bar scope"))
        let scope = NSPopUpButton(frame: .zero, pullsDown: false)
        scope.identifier = .init("nativeStatusBarScope")
        for value in NvimMateStatusBarScope.allCases {
            scope.addItem(withTitle: value.title)
            scope.lastItem?.representedObject = value.rawValue
        }
        scope.selectItem(withTitle: NvimMateStatusBarPreferences.scope.title)
        scope.target = self
        scope.action = #selector(scopeChanged(_:))
        addArrangedSubview(label)
        addArrangedSubview(scope)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func scopeChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let scope = NvimMateStatusBarScope(rawValue: raw)
        else { return }
        NvimMateStatusBarPreferences.setScope(scope)
        settingsDidChange()
    }
}

@MainActor private final class NativeStatusBarSession: EditorExtensionSession {
    private struct SetupError: Error {}

    private static let method = "nvimmate_statusbar"
    private let context: EditorExtensionContext
    private let owner = UUID().uuidString
    private let globalStatusBar = NvimMateStatusBarView(frame: .zero)
    private var splitStatusBars: [UInt64: NvimMateStatusBarView] = [:]
    private var model = NvimMateStatusBarModel()
    private var appliedScope = NvimMateStatusBarPreferences.scope
    private var subscription: NeovimExtensionNotificationSubscription?
    private var notificationTask: Task<Void, Never>?
    private var isStarted = false

    init(context: EditorExtensionContext) {
        self.context = context
    }

    func start() async throws {
        guard !isStarted else { return }
        isStarted = true
        installPresentation(for: appliedScope)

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
            .string(NvimMateStatusBarAdapter.setupLua),
            .array([.string(owner), .string(appliedScope.rawValue)]),
        ])
        try Task.checkCancellation()
        guard isStarted else { throw CancellationError() }
        if response.isError {
            Log.rpc.error(
                "NvimMate native status bar setup was rejected by Neovim")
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
        globalStatusBar.apply(.hidden)
        context.accessories.unmountBottom(globalStatusBar)
        removeSplitStatusBars()
        context.neovim.notifyInInputOrder("nvim_exec_lua", [
            .string(NvimMateStatusBarAdapter.restoreLua),
            .array([.string(owner)]),
        ])
    }

    func editorDidUpdate() {
        guard isStarted else { return }
        let scope = NvimMateStatusBarPreferences.scope
        if scope != appliedScope {
            appliedScope = scope
            installPresentation(for: scope)
            context.neovim.notifyInInputOrder("nvim_exec_lua", [
                .string(NvimMateStatusBarAdapter.setScopeLua),
                .array([.string(owner), .string(scope.rawValue)]),
            ])
        }
        render(model.state)
    }

    private func apply(_ notification: NeovimExtensionNotification) {
        guard notification.method == Self.method,
              let event = NvimMateStatusBarEvent(
                arguments: notification.arguments,
                limits: NvimMateStatusBarLimits()),
              let state = model.apply(event) else { return }
        render(state)
    }

    private func installPresentation(for scope: NvimMateStatusBarScope) {
        switch scope {
        case .activeWindow:
            removeSplitStatusBars()
            guard let snapshot = context.overlays.snapshot else { return }
            globalStatusBar.setEditorMetrics(
                cellSize: snapshot.cellSize, isActive: snapshot.isActive,
                interfaceSize: context.interfaceSize())
            _ = context.accessories.mountBottom(
                globalStatusBar, height: globalStatusBar.preferredHeight)
        case .eachSplit:
            globalStatusBar.apply(.hidden)
            context.accessories.unmountBottom(globalStatusBar)
        }
    }

    private func render(_ state: NvimMateStatusBarSnapshot) {
        guard let surface = context.overlays.snapshot else { return }
        switch appliedScope {
        case .activeWindow:
            removeSplitStatusBars()
            globalStatusBar.setEditorMetrics(
                cellSize: surface.cellSize, isActive: surface.isActive,
                interfaceSize: context.interfaceSize())
            _ = context.accessories.mountBottom(
                globalStatusBar, height: globalStatusBar.preferredHeight)
            globalStatusBar.apply(
                state.isVisible ? state.currentPane?.status ?? .hidden : .hidden)
        case .eachSplit:
            context.accessories.unmountBottom(globalStatusBar)
            renderSplitStatusBars(state, surface: surface)
        }
    }

    private func renderSplitStatusBars(
        _ state: NvimMateStatusBarSnapshot,
        surface: EditorSurfaceSnapshot
    ) {
        let panes = state.isVisible ? state.panes.filter { pane in
            !state.occlusions.contains { $0.intersects(pane) }
        } : []
        let activeIDs = Set(panes.map(\.windowID))
        let staleIDs = splitStatusBars.keys.filter {
            !activeIDs.contains($0)
        }
        for windowID in staleIDs {
            if let statusBar = splitStatusBars.removeValue(forKey: windowID) {
                context.overlays.unmount(statusBar)
            }
        }
        for pane in panes {
            let statusBar: NvimMateStatusBarView
            if let existing = splitStatusBars[pane.windowID] {
                statusBar = existing
            } else {
                statusBar = NvimMateStatusBarView(frame: .zero)
                splitStatusBars[pane.windowID] = statusBar
                context.overlays.mount(statusBar, level: .chrome)
            }
            statusBar.setEditorMetrics(
                cellSize: surface.cellSize,
                isActive: surface.isActive && pane.isCurrent,
                interfaceSize: context.interfaceSize())
            statusBar.apply(pane.status)
            if let frame = NvimMateStatusBarGeometry.frame(
                for: pane, editorBounds: surface.editorBounds,
                cellSize: surface.cellSize) {
                statusBar.frame = frame
                statusBar.isHidden = false
            } else {
                statusBar.isHidden = true
            }
        }
    }

    private func removeSplitStatusBars() {
        for statusBar in splitStatusBars.values {
            context.overlays.unmount(statusBar)
        }
        splitStatusBars.removeAll()
    }
}
