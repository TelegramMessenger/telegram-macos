import Dispatch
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
    private let registry: DesktopFilePanelRegistry
    private let mimeTypeLookup: (String) -> String?
    private let filenameExtensionLookup: (String) -> String?

    public func mimeType(forExtension ext: String) -> String? {
        mimeTypeLookup(ext)
    }

    public func filenameExtension(forMIMEType type: String) -> String? {
        filenameExtensionLookup(type)
    }

    public convenience init(bus: PortalBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.init(bus: bus, deliver: deliver, mimeType: LinuxFileIcons.mimeType(forExtension:), filenameExtension: LinuxFileIcons.filenameExtension(forMIMEType:))
    }

    init(bus: PortalBus, deliver: @escaping (@escaping () -> Void) -> Void,
         mimeType: @escaping (String) -> String?, filenameExtension: @escaping (String) -> String?) {
        self.bus = bus
        self.mimeTypeLookup = mimeType
        self.filenameExtensionLookup = filenameExtension
        self.registry = DesktopFilePanelRegistry(deliver: deliver) { window, cancel in
            (window as? PortalParentWindow)?.observeClose(cancel)
        }
    }

    public func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        let token = PortalFileChooserRequest.makeToken()
        let request = PortalFileChooserRequest(open: request, host: host, token: token)
        return present(request, token: token, host: host, willPresent: willPresent, result: { $0.files(for: request) }, completion: completion)
    }

    public func choosePhotos(limit: Int, in window: AnyObject, completion: @escaping ([PlatformPhoto]) -> Void) -> PlatformPanel? {
        choosePhotosFromOpenPanel(limit: limit, in: window, completion: completion)
    }

    public func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        let token = PortalFileChooserRequest.makeToken()
        let request = PortalFileChooserRequest(save: request, host: host, token: token)
        return present(request, token: token, host: host, willPresent: willPresent, result: { $0.file(for: request) }, completion: completion)
    }

    public func cancelAll() {
        registry.cancelAll()
    }

    private func present<Value>(_ request: PortalFileChooserRequest, token: String, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                                result: @escaping (PortalFileChooserResponse) -> PlatformPanelResult<Value>,
                                completion: @escaping (PlatformPanelResult<Value>) -> Void) -> PlatformPanel {
        registry.present(host: host, willPresent: willPresent, completion: completion) { panel in
            runPortalRequest(
                panel: panel,
                expectedHandle: PortalFileChooserRequest.handlePath(sender: bus.uniqueName, token: token),
                onResponse: bus.onResponse,
                onServiceLoss: bus.onServiceLoss,
                send: { bus.send(request, reply: $0) },
                close: { [bus] in bus.close(handle: $0) },
                mapResponse: result
            )
        }
    }
}

func runPortalRequest<Response, Value>(
    panel: DesktopFilePanel<Value>,
    expectedHandle: String,
    onResponse: @escaping (String, @escaping (Response) -> Void) -> PlatformObservation,
    onServiceLoss: @escaping (@escaping () -> Void) -> PlatformObservation,
    send: (@escaping (String?) -> Void) -> Void,
    close: ((String) -> Void)? = nil,
    mapResponse: @escaping (Response) -> PlatformPanelResult<Value>,
    failure: PlatformPanelResult<Value> = .failed
) {
    let handles = PortalHandleState(expectedHandle: expectedHandle)
    let listen: (String) -> PlatformObservation = { [weak panel] handle in
        let observation = onResponse(handle) { response in
            guard let panel, handles.accepts(handle: handle), panel.isOpen else { return }
            panel.complete(mapResponse(response))
        }
        panel?.keep(observation)
        return observation
    }
    handles.setExpectedObservation(listen(expectedHandle))
    panel.keep(onServiceLoss { [weak panel] in panel?.complete(failure) })
    guard panel.isOpen else { return }
    send { handle in
        guard let handle else { return panel.complete(failure) }
        if let old = handles.switchTo(actualHandle: handle), panel.isOpen {
            old.cancel()
            _ = listen(handle)
        }
        if let close {
            panel.setCancelHandler { close(handle) }
        }
    }
}

private final class PortalHandleState {
    private let lock = NSLock()
    private var expectedHandle: String?
    private var activeHandle: String?
    private var expectedObservation: PlatformObservation?

    init(expectedHandle: String) {
        self.expectedHandle = expectedHandle
    }

    func setExpectedObservation(_ observation: PlatformObservation) {
        lock.withLock { expectedObservation = observation }
    }

    func accepts(handle: String) -> Bool {
        lock.withLock { activeHandle == handle || (activeHandle == nil && expectedHandle == handle) }
    }

    func switchTo(actualHandle: String) -> PlatformObservation? {
        lock.withLock {
            let changed = actualHandle != expectedHandle
            expectedHandle = nil
            activeHandle = actualHandle
            guard changed else { return nil }
            let old = expectedObservation
            expectedObservation = nil
            return old
        }
    }
}
