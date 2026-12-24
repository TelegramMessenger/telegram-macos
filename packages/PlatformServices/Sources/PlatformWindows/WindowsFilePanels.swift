import Dispatch
import Foundation
import PlatformServices

public protocol WindowsFileDialogSession: AnyObject {
    func cancel()
}

public protocol WindowsFileDialogDriver: AnyObject {
    func present(_ request: WindowsFileDialogRequest, completion: @escaping (WindowsFileDialogResponse) -> Void) -> WindowsFileDialogSession?
}

public final class WindowsFilePanels: PlatformFilePanels {
    private let driver: WindowsFileDialogDriver
    private let owner: WindowsParentWindow?
    private let registry: DesktopFilePanelRegistry

    public init(driver: WindowsFileDialogDriver, owner: WindowsParentWindow? = nil, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.driver = driver
        self.owner = owner
        self.registry = DesktopFilePanelRegistry(deliver: deliver) { window, cancel in
            (window as? WindowsParentWindow)?.observeClose(cancel)
        }
    }

    public func mimeType(forExtension ext: String) -> String? {
        WindowsFileTypeLookup.mimeType(forExtension: ext)
    }

    public func filenameExtension(forMIMEType type: String) -> String? {
        WindowsFileTypeLookup.filenameExtension(forMIMEType: type)
    }

    @discardableResult
    public func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        let host = owned(host), dialog = WindowsFileDialogRequest(open: request, host: host)
        return present(dialog, host: host, willPresent: willPresent, result: { $0.files(for: dialog) }, completion: completion)
    }

    @discardableResult
    public func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        let host = owned(host), dialog = WindowsFileDialogRequest(save: request, host: host)
        return present(dialog, host: host, willPresent: willPresent, result: { $0.file(for: dialog) }, completion: completion)
    }

    public func cancelAll() {
        registry.cancelAll()
    }

    private func owned(_ host: PlatformPanelHost) -> PlatformPanelHost {
        if case .sheet = host { return host }
        return owner.map { .sheet(window: $0) } ?? host
    }

    private func present<Value>(_ request: WindowsFileDialogRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                                result: @escaping (WindowsFileDialogResponse) -> PlatformPanelResult<Value>,
                                completion: @escaping (PlatformPanelResult<Value>) -> Void) -> PlatformPanel {
        registry.present(host: host, willPresent: willPresent, completion: completion) { panel in
            guard let session = driver.present(request, completion: { response in
                panel.complete(result(response))
            }) else {
                panel.complete(.failed)
                return
            }
            panel.setCancelHandler { session.cancel() }
        }
    }

    public func choosePhotos(limit: Int, in window: AnyObject, completion: @escaping ([PlatformPhoto]) -> Void) -> PlatformPanel? {
        choosePhotosFromOpenPanel(limit: limit, in: window, completion: completion)
    }
}
