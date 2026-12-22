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
        let token = Self.makeToken()
        let request = PortalFileChooserRequest(open: request, host: host, token: token)
        return present(request, token: token, host: host, willPresent: willPresent, result: { $0.files(for: request) }, completion: completion)
    }

    public func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        let token = Self.makeToken()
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

    private static func makeToken() -> String {
        "tg" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }
}

private final class PortalPanel<Value>: PlatformPanel {
    private let bus: PortalBus
    private let result: (PortalFileChooserResponse) -> PlatformPanelResult<Value>
    private let lock = NSLock()
    private var finish: ((PlatformPanel, PlatformPanelResult<Value>) -> Void)?
    private var observations: [PlatformObservation] = []
    private var handle: String?
    private var closesOnReply = false

    init(bus: PortalBus, result: @escaping (PortalFileChooserResponse) -> PlatformPanelResult<Value>,
         finish: @escaping (PlatformPanel, PlatformPanelResult<Value>) -> Void) {
        self.bus = bus
        self.result = result
        self.finish = finish
    }

    func start(_ request: PortalFileChooserRequest, expectedHandle: String) {
        let predicted = observeResponse(on: expectedHandle)
        keep(predicted)
        keep(bus.onServiceLoss { [weak self] in self?.complete(.failed) })
        guard lock.withLock({ finish != nil }) else { return }
        bus.send(request) { [self] handle in
            guard let handle = handle else { return complete(.failed) }
            let (close, replace) = lock.withLock {
                self.handle = handle
                let replace = finish != nil && handle != expectedHandle
                if replace { observations.removeAll { $0 === predicted } }
                return (closesOnReply, replace)
            }
            if close { bus.close(handle: handle) }
            if replace {
                keep(observeResponse(on: handle))
                predicted.cancel()
            }
        }
    }

    func cancel() {
        complete(.cancelled, closing: true)
    }

    private func observeResponse(on handle: String) -> PlatformObservation {
        bus.onResponse(handle: handle) { [weak self] response in
            guard let self = self else { return }
            self.complete(self.result(response), source: handle)
        }
    }

    func keep(_ observation: PlatformObservation) {
        let isOpen: Bool = lock.withLock {
            if finish != nil { observations.append(observation) }
            return finish != nil
        }
        if !isOpen { observation.cancel() }
    }

    private func complete(_ result: @autoclosure () -> PlatformPanelResult<Value>, closing: Bool = false, source: String? = nil) {
        lock.lock()
        guard let finish = finish, source == nil || handle == nil || source == handle else { return lock.unlock() }
        let observations = self.observations
        let openHandle = closing ? handle : nil
        closesOnReply = closing && handle == nil
        self.finish = nil
        self.observations = []
        lock.unlock()
        observations.forEach { $0.cancel() }
        if let handle = openHandle { bus.close(handle: handle) }
        finish(self, result())
    }
}
