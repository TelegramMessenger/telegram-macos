import Dispatch
import Foundation

public final class DesktopFilePanels: OpenPanelPhotoPicker {
    public var prefersMediaPicker = false
    public var choosesFoldersWithFiles = false
    private let registry: DesktopFilePanelRegistry
    private let mimeTypeLookup: (String) -> String?
    private let filenameExtensionLookup: (String) -> String?
    private let resolveHost: (PlatformPanelHost) -> PlatformPanelHost
    private let startOpen: (PlatformOpenPanelRequest, PlatformPanelHost, DesktopFilePanel<[URL]>) -> Void
    private let startSave: (PlatformSavePanelRequest, PlatformPanelHost, DesktopFilePanel<URL>) -> Void

    public init(
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
        observeParentClose: @escaping (AnyObject, @escaping () -> Void) -> PlatformObservation? = { _, _ in nil },
        mimeType: @escaping (String) -> String? = { _ in nil },
        filenameExtension: @escaping (String) -> String? = { _ in nil },
        resolveHost: @escaping (PlatformPanelHost) -> PlatformPanelHost = { $0 },
        startOpen: @escaping (PlatformOpenPanelRequest, PlatformPanelHost, DesktopFilePanel<[URL]>) -> Void,
        startSave: @escaping (PlatformSavePanelRequest, PlatformPanelHost, DesktopFilePanel<URL>) -> Void = { _, _, panel in panel.complete(.failed) }
    ) {
        self.registry = DesktopFilePanelRegistry(deliver: deliver, observeParentClose: observeParentClose)
        self.mimeTypeLookup = mimeType
        self.filenameExtensionLookup = filenameExtension
        self.resolveHost = resolveHost
        self.startOpen = startOpen
        self.startSave = startSave
    }

    public func mimeType(forExtension ext: String) -> String? { mimeTypeLookup(ext) }
    public func filenameExtension(forMIMEType type: String) -> String? { filenameExtensionLookup(type) }

    @discardableResult
    public func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        let host = resolveHost(host)
        return registry.present(host: host, willPresent: willPresent, completion: completion) { startOpen(request, host, $0) }
    }

    @discardableResult
    public func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        let host = resolveHost(host)
        return registry.present(host: host, willPresent: willPresent, completion: completion) { startSave(request, host, $0) }
    }

    public func cancelAll() { registry.cancelAll() }
    public func cancel(over window: AnyObject) { registry.panels(over: window).forEach { $0.cancel() } }
    public func isOpen(over window: AnyObject) -> Bool { registry.isOpen(over: window) }
}

public final class DesktopFilePanelRegistry {
    private let deliver: (@escaping () -> Void) -> Void
    private let observeParentClose: (AnyObject, @escaping () -> Void) -> PlatformObservation?
    private let lock = NSLock()
    private var active: [ObjectIdentifier: (panel: PlatformPanel, window: () -> AnyObject?)] = [:]

    public init(deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
                observeParentClose: @escaping (AnyObject, @escaping () -> Void) -> PlatformObservation?) {
        self.deliver = deliver
        self.observeParentClose = observeParentClose
    }

    deinit { cancelAll() }

    public func cancelAll() {
        panels(over: nil).forEach { $0.cancel() }
    }
    public func isOpen(over window: AnyObject) -> Bool { !panels(over: window).isEmpty }

    fileprivate func panels(over window: AnyObject?) -> AnyCollection<PlatformPanel> {
        AnyCollection(lock.withLock { active.values }.lazy.filter { window == nil || $0.window() === window }.map(\.panel))
    }

    public func present<Value>(host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                               completion: @escaping (PlatformPanelResult<Value>) -> Void,
                               start: (DesktopFilePanel<Value>) -> Void) -> PlatformPanel {
        let panel = DesktopFilePanel<Value> { [weak self, deliver] panel, outcome in
            self?.lock.withLock { self?.active[ObjectIdentifier(panel)] = nil }
            deliver { completion(outcome) }
        }
        var parent: AnyObject?
        if case let .sheet(window) = host { parent = window }
        lock.withLock { active[ObjectIdentifier(panel)] = (panel, { [weak parent] in parent }) }
        if let parent, let observation = observeParentClose(parent, { [weak panel] in panel?.cancel() }) {
            panel.keep(observation)
        }
        willPresent?(panel)
        if panel.isOpen {
            start(panel)
        }
        return panel
    }
}

public final class DesktopFilePanel<Value>: PlatformPanel {
    private let lock = NSLock()
    private var finish: ((PlatformPanel, PlatformPanelResult<Value>) -> Void)?
    private var observations: [PlatformObservation] = []
    private var cancelHandler: (() -> Void)?
    private var cancelledBeforeHandler = false

    public init(finish: @escaping (PlatformPanel, PlatformPanelResult<Value>) -> Void) {
        self.finish = finish
    }

    public var isOpen: Bool { lock.withLock { finish != nil } }

    public func keep(_ observation: PlatformObservation) {
        let open: Bool = lock.withLock {
            if finish != nil { observations.append(observation) }
            return finish != nil
        }
        if !open { observation.cancel() }
    }

    public func setCancelHandler(_ handler: @escaping () -> Void) {
        var replacement: (() -> Void)? = handler
        let runNow: Bool = lock.withLock {
            if cancelledBeforeHandler {
                cancelledBeforeHandler = false
                return true
            }
            if finish != nil {
                swap(&cancelHandler, &replacement)
            }
            return false
        }
        withExtendedLifetime(replacement) {
            if runNow { handler() }
        }
    }

    public func cancel() {
        complete(.cancelled, runCancelHandler: true)
    }

    public func complete(_ outcome: PlatformPanelResult<Value>, runCancelHandler: Bool = false) {
        let state: (finish: ((PlatformPanel, PlatformPanelResult<Value>) -> Void)?, observations: [PlatformObservation], onCancel: (() -> Void)?) = lock.withLock {
            guard let finish else { return (nil, [], nil) }
            self.finish = nil
            let observations = self.observations
            self.observations = []
            let onCancel = self.cancelHandler
            if runCancelHandler, self.cancelHandler == nil {
                self.cancelledBeforeHandler = true
            }
            self.cancelHandler = nil
            return (finish, observations, onCancel)
        }
        guard let finish = state.finish else { return }
        state.observations.forEach { $0.cancel() }
        withExtendedLifetime(state.onCancel) {
            if runCancelHandler { state.onCancel?() }
        }
        finish(self, outcome)
    }
}
