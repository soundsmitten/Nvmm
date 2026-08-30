//
//  Nvmm
//  EditorExtension.swift
//
//  Minimal compile-time extension ownership and editor host capabilities.
//

import Cocoa
import os

nonisolated struct EditorExtensionDescriptor: Sendable, Equatable {
    let id: String
    let name: String
    let summary: String
    let isEnabledByDefault: Bool
}

@MainActor protocol EditorExtensionFactory {
    var descriptor: EditorExtensionDescriptor { get }
    func makeSession(context: EditorExtensionContext) -> any EditorExtensionSession
}

@MainActor protocol EditorExtensionSession: AnyObject {
    func start() async throws
    func stop()
    func editorDidUpdate()
}

extension EditorExtensionSession {
    func editorDidUpdate() {}
}

nonisolated enum EditorAnchor: Sendable, Equatable {
    case cursor
    case cellsBeforeCursor(Int)
}

@MainActor struct EditorSurfaceSnapshot {
    let editorBounds: CGRect
    let cellSize: CGSize
    let font: NSFont
    let isActive: Bool
}

@MainActor final class EditorOverlayHost {
    private weak var containerView: NSView?
    private let snapshotProvider: () -> EditorSurfaceSnapshot?
    private let anchorProvider: (EditorAnchor) -> CGRect?

    init(containerView: NSView,
         snapshot: @escaping () -> EditorSurfaceSnapshot?,
         anchor: @escaping (EditorAnchor) -> CGRect?) {
        self.containerView = containerView
        snapshotProvider = snapshot
        anchorProvider = anchor
    }

    convenience init(containerView: NSView,
                     gridView: GridView,
                     font: @escaping () -> NSFont?,
                     isActive: @escaping () -> Bool) {
        self.init(
            containerView: containerView,
            snapshot: { [weak containerView, weak gridView] in
                guard let containerView, let gridView, let font = font() else {
                    return nil
                }
                return EditorSurfaceSnapshot(
                    editorBounds: containerView.convert(
                        gridView.bounds, from: gridView),
                    cellSize: gridView.cellSize,
                    font: font,
                    isActive: isActive())
            },
            anchor: { [weak containerView, weak gridView] anchor in
                guard let containerView, let gridView else { return nil }
                let offset: Int?
                switch anchor {
                case .cursor: offset = nil
                case .cellsBeforeCursor(let count): offset = count
                }
                guard let rect = gridView.insertionRect(offset: offset) else {
                    return nil
                }
                return containerView.convert(rect, from: gridView)
            })
    }

    var snapshot: EditorSurfaceSnapshot? { snapshotProvider() }

    func anchorRect(for anchor: EditorAnchor) -> CGRect? {
        anchorProvider(anchor)
    }

    func mount(_ view: NSView) {
        guard view.superview == nil else { return }
        containerView?.addSubview(view)
    }

    func unmount(_ view: NSView) {
        view.removeFromSuperview()
    }
}

typealias NeovimExtensionNotification = RPCNotification

nonisolated struct NeovimExtensionNotificationSubscription: Sendable {
    let id: UUID
    let notifications: AsyncStream<NeovimExtensionNotification>
}

@MainActor final class ExtensionNotificationRouter {
    private var subscribers: [UUID: (
        methods: Set<String>,
        continuation: AsyncStream<NeovimExtensionNotification>.Continuation
    )] = [:]
    private var task: Task<Void, Never>?

    init(process: NeovimProcess) {
        task = Task { [weak self] in
            for await notification in process.customNotifications {
                guard !Task.isCancelled else { return }
                self?.publish(notification)
            }
        }
    }

    func subscribe(named methods: Set<String>)
        -> NeovimExtensionNotificationSubscription {
        let id = UUID()
        let pair = AsyncStream.makeStream(
            of: NeovimExtensionNotification.self,
            bufferingPolicy: .bufferingNewest(8))
        subscribers[id] = (methods, pair.continuation)
        return NeovimExtensionNotificationSubscription(
            id: id, notifications: pair.stream)
    }

    func unsubscribe(_ id: UUID) {
        subscribers.removeValue(forKey: id)?.continuation.finish()
    }

    func invalidate() {
        task?.cancel()
        task = nil
        for subscriber in subscribers.values {
            subscriber.continuation.finish()
        }
        subscribers.removeAll()
    }

    private func publish(_ notification: RPCNotification) {
        for subscriber in subscribers.values
        where subscriber.methods.contains(notification.method) {
            subscriber.continuation.yield(notification)
        }
    }
}

@MainActor final class ExtensionNeovimClient {
    private let process: NeovimProcess
    private let notifications: ExtensionNotificationRouter
    private let orderedAction: (NvimCommand) -> Void

    init(process: NeovimProcess,
         notifications: ExtensionNotificationRouter,
         orderedAction: @escaping (NvimCommand) -> Void) {
        self.process = process
        self.notifications = notifications
        self.orderedAction = orderedAction
    }

    func request(_ method: String, _ arguments: [MPValue] = []) async throws
        -> RPCResponse {
        try await process.request(method, arguments)
    }

    func notifications(named methods: Set<String>) async
        -> NeovimExtensionNotificationSubscription {
        notifications.subscribe(named: methods)
    }

    func unsubscribe(_ subscription: NeovimExtensionNotificationSubscription) {
        notifications.unsubscribe(subscription.id)
    }

    func notifyInInputOrder(_ method: String,
                            _ arguments: [MPValue] = []) {
        orderedAction(.rpcNotification(method: method, arguments: arguments))
    }
}

@MainActor struct EditorExtensionContext {
    let neovim: ExtensionNeovimClient
    let overlays: EditorOverlayHost
}

@MainActor final class EditorExtensionRegistry {
    private static let defaultsPrefix = "NVExtension."

    let factories: [any EditorExtensionFactory]
    private var observers: [UUID: () -> Void] = [:]

    init(factories: [any EditorExtensionFactory]) {
        self.factories = factories
    }

    func isEnabled(_ descriptor: EditorExtensionDescriptor) -> Bool {
        let key = defaultsKey(for: descriptor.id)
        guard UserDefaults.standard.object(forKey: key) != nil else {
            return descriptor.isEnabledByDefault
        }
        return UserDefaults.standard.bool(forKey: key)
    }

    func setEnabled(_ enabled: Bool, for descriptor: EditorExtensionDescriptor) {
        guard enabled != isEnabled(descriptor) else { return }
        UserDefaults.standard.set(enabled, forKey: defaultsKey(for: descriptor.id))
        for observer in observers.values { observer() }
    }

    func observe(_ observer: @escaping () -> Void) -> UUID {
        let id = UUID()
        observers[id] = observer
        return id
    }

    func removeObserver(_ id: UUID) {
        observers.removeValue(forKey: id)
    }

    private func defaultsKey(for id: String) -> String {
        Self.defaultsPrefix + id + ".enabled"
    }
}

@MainActor final class EditorExtensionHost {
    private let registry: EditorExtensionRegistry
    private let overlays: EditorOverlayHost
    private let orderedAction: (NvimCommand) -> Void
    private var process: NeovimProcess?
    private var notifications: ExtensionNotificationRouter?
    private var sessions: [String: any EditorExtensionSession] = [:]
    private var startTasks: [String: Task<Void, Never>] = [:]
    private var registryObserver: UUID?

    init(registry: EditorExtensionRegistry,
         overlays: EditorOverlayHost,
         orderedAction: @escaping (NvimCommand) -> Void) {
        self.registry = registry
        self.overlays = overlays
        self.orderedAction = orderedAction
        registryObserver = registry.observe { [weak self] in
            self?.reconcile()
        }
    }

    func attach(to process: NeovimProcess) {
        detach()
        self.process = process
        notifications = ExtensionNotificationRouter(process: process)
        reconcile()
    }

    func detach() {
        startTasks.values.forEach { $0.cancel() }
        startTasks.removeAll()
        sessions.values.forEach { $0.stop() }
        sessions.removeAll()
        notifications?.invalidate()
        notifications = nil
        process = nil
    }

    func invalidate() {
        detach()
        if let registryObserver {
            registry.removeObserver(registryObserver)
            self.registryObserver = nil
        }
    }

    func editorDidUpdate() {
        sessions.values.forEach { $0.editorDidUpdate() }
    }

    private func reconcile() {
        guard let process, let notifications else {
            detach()
            return
        }

        for factory in registry.factories {
            let descriptor = factory.descriptor
            if registry.isEnabled(descriptor) {
                guard sessions[descriptor.id] == nil else { continue }
                let client = ExtensionNeovimClient(
                    process: process, notifications: notifications,
                    orderedAction: orderedAction)
                let session = factory.makeSession(context: EditorExtensionContext(
                    neovim: client, overlays: overlays))
                sessions[descriptor.id] = session
                startTasks[descriptor.id] = Task { [weak self, weak session] in
                    do {
                        try await session?.start()
                    } catch is CancellationError {
                        return
                    } catch {
                        Log.app.error(
                            "Extension \(descriptor.id, privacy: .public) failed to start: \(error)")
                        session?.stop()
                        self?.sessions.removeValue(forKey: descriptor.id)
                    }
                    self?.startTasks.removeValue(forKey: descriptor.id)
                }
            } else {
                startTasks.removeValue(forKey: descriptor.id)?.cancel()
                sessions.removeValue(forKey: descriptor.id)?.stop()
            }
        }
    }
}
