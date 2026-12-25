import Dispatch
import Foundation
import PlatformServices

public protocol WindowsFileDialogSession: AnyObject {
    func cancel()
}

public protocol WindowsFileDialogDriver: AnyObject {
    func present(_ request: WindowsFileDialogRequest, completion: @escaping (WindowsFileDialogResponse) -> Void) -> WindowsFileDialogSession?
}

public typealias WindowsFilePanels = DesktopFilePanels

public extension DesktopFilePanels {
    convenience init(driver: WindowsFileDialogDriver, owner: WindowsParentWindow? = nil, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        func start<Value>(_ request: WindowsFileDialogRequest, panel: DesktopFilePanel<Value>,
                          result: @escaping (WindowsFileDialogResponse) -> PlatformPanelResult<Value>) {
            guard let session = driver.present(request, completion: { panel.complete(result($0)) }) else {
                panel.complete(.failed)
                return
            }
            panel.setCancelHandler { session.cancel() }
        }
        self.init(
            deliver: deliver,
            observeParentClose: { ($0 as? WindowsParentWindow)?.observeClose($1) },
            mimeType: { WindowsFileTypeLookup.mimeType(forExtension: $0) },
            filenameExtension: { WindowsFileTypeLookup.filenameExtension(forMIMEType: $0) },
            resolveHost: { if case .sheet = $0 { return $0 }; return owner.map { .sheet(window: $0) } ?? $0 },
            startOpen: { req, host, panel in
                let dialog = WindowsFileDialogRequest(open: req, host: host)
                start(dialog, panel: panel) { $0.files(for: dialog) }
            },
            startSave: { req, host, panel in
                let dialog = WindowsFileDialogRequest(save: req, host: host)
                start(dialog, panel: panel) { $0.file(for: dialog) }
            }
        )
    }
}
