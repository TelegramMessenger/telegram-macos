import Foundation
import PlatformServices

public protocol PortalBus: AnyObject {
    var uniqueName: String { get }
    func onResponse(handle: String, _ handler: @escaping (PortalFileChooserResponse) -> Void) -> PlatformObservation
    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation
    func send(_ request: PortalFileChooserRequest, reply: @escaping (_ handle: String?) -> Void)
    func close(handle: String)
}

public final class PortalFilePanels: PlatformFilePanels {
    private let bus: PortalBus
    private let deliver: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var active: [ObjectIdentifier: PlatformPanel] = [:]

    public init(bus: PortalBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.bus = bus
        self.deliver = deliver
    }

    deinit { cancelAll() }

    public func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        let token = PortalFileChooserRequest.makeToken()
        let request = PortalFileChooserRequest(open: request, host: host, token: token)
        return present(request, token: token, host: host, willPresent: willPresent, result: { $0.files(for: request) }, completion: completion)
    }

    public func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        let token = PortalFileChooserRequest.makeToken()
        let request = PortalFileChooserRequest(save: request, host: host, token: token)
        return present(request, token: token, host: host, willPresent: willPresent, result: { $0.file(for: request) }, completion: completion)
    }

    public func cancelAll() {
        let panels = lock.withLock { Array(active.values) }
        panels.forEach { $0.cancel() }
    }

    private func present<Value>(_ request: PortalFileChooserRequest, token: String, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                                result: @escaping (PortalFileChooserResponse) -> PlatformPanelResult<Value>,
                                completion: @escaping (PlatformPanelResult<Value>) -> Void) -> PlatformPanel {
        let panel = PortalPanel(bus: bus, result: result) { [weak self, deliver] panel, result in
            self?.forget(panel)
            deliver { completion(result) }
        }
        lock.withLock { active[ObjectIdentifier(panel)] = panel }
        if case let .sheet(window) = host, let parent = window as? PortalParentWindow {
            panel.keep(parent.observeClose { [weak panel] in panel?.cancel() })
        }
        willPresent?(panel)
        panel.start(request, expectedHandle: PortalFileChooserRequest.handlePath(sender: bus.uniqueName, token: token))
        return panel
    }

    private func forget(_ panel: PlatformPanel) {
        lock.withLock { active[ObjectIdentifier(panel)] = nil }
    }
}

private final class PortalPanel<Value>: PlatformPanel {
    private let bus: PortalBus
    private let result: (PortalFileChooserResponse) -> PlatformPanelResult<Value>
    private let lock = NSLock()
    private var finish: ((PlatformPanel, PlatformPanelResult<Value>) -> Void)?
    private var observations: [PlatformObservation] = []
    private var expectedHandle: String?
    private var activeHandle: String?
    private var expectedObservation: PlatformObservation?
    private final class PendingReply { var closeOnArrival = false }
    private let pending = PendingReply()

    init(bus: PortalBus, result: @escaping (PortalFileChooserResponse) -> PlatformPanelResult<Value>,
         finish: @escaping (PlatformPanel, PlatformPanelResult<Value>) -> Void) {
        self.bus = bus
        self.result = result
        self.finish = finish
    }

    func start(_ request: PortalFileChooserRequest, expectedHandle: String) {
        lock.withLock { self.expectedHandle = expectedHandle }
        let expectedObservation = listen(to: expectedHandle)
        lock.withLock { self.expectedObservation = expectedObservation }
        keep(bus.onServiceLoss { [weak self] in self?.complete(.failed) })
        guard lock.withLock({ finish != nil }) else { return }
        bus.send(request) { [weak self, weak bus, lock, pending] handle in
            guard let handle else { self?.complete(.failed); return }
            let panel = self
            let switched: (old: PlatformObservation?, closes: Bool) = lock.withLock {
                if pending.closeOnArrival {
                    pending.closeOnArrival = false
                    return (nil, true)
                }
                guard let panel, panel.finish != nil, let expected = panel.expectedHandle else { return (nil, false) }
                panel.expectedHandle = nil
                panel.activeHandle = handle
                guard handle != expected else { return (nil, false) }
                let old = panel.expectedObservation
                panel.expectedObservation = nil
                return (old, false)
            }
            if switched.closes {
                bus?.close(handle: handle)
            } else if let old = switched.old, let panel {
                old.cancel()
                if lock.withLock({ panel.finish != nil && panel.activeHandle == handle }) {
                    panel.listen(to: handle)
                }
            }
        }
    }

    func cancel() {
        complete(.cancelled, closing: true)
    }

    @discardableResult
    private func listen(to handle: String) -> PlatformObservation {
        let observation = bus.onResponse(handle: handle) { [weak self] response in
            guard let self = self else { return }
            self.lock.lock()
            let accepted = self.finish != nil
                && (self.activeHandle == handle || (self.activeHandle == nil && self.expectedHandle == handle))
            let result = accepted ? self.result(response) : nil
            self.lock.unlock()
            if let result {
                self.complete(result)
            }
        }
        keep(observation)
        return observation
    }

    func keep(_ observation: PlatformObservation) {
        let isOpen: Bool = lock.withLock {
            if finish != nil { observations.append(observation) }
            return finish != nil
        }
        if !isOpen { observation.cancel() }
    }

    private func complete(_ result: PlatformPanelResult<Value>, closing: Bool = false) {
        lock.lock()
        guard let finish = finish else { return lock.unlock() }
        let observations = self.observations
        let openHandle = closing ? activeHandle : nil
        pending.closeOnArrival = closing && activeHandle == nil
        self.finish = nil
        self.observations = []
        self.expectedHandle = nil
        self.activeHandle = nil
        self.expectedObservation = nil
        lock.unlock()
        observations.forEach { $0.cancel() }
        if let handle = openHandle { bus.close(handle: handle) }
        finish(self, result)
    }
}
