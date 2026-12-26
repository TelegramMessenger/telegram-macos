import Foundation
import PlatformServices

public protocol LinuxPreviewerBus: AnyObject {
    func showPreview(uri: String, reply: @escaping (Bool) -> Void)
    func hidePreview() -> Bool
    func observePreviewer(_ isVisible: @escaping (Bool) -> Void) -> PlatformObservation
}

public extension LinuxPreviewerBus {
    func hidePreview() -> Bool { false }
}

public typealias LinuxFilePreviews = DesktopFilePreviews

public extension DesktopFilePreviews {
    convenience init(bus: LinuxPreviewerBus, workspace: PlatformWorkspace, deliver: @escaping Deliver = { DispatchQueue.main.async(execute: $0) }) {
        self.init(workspace: workspace, deliver: deliver, observe: bus.observePreviewer,
            dismiss: bus.hidePreview,
            location: { PortalWorkspace.localPath($0, allowDirectory: false).flatMap(LinuxFileThumbnails.uri(forPath:)).map { .previewer($0) } },
            present: { uri, _, reply in bus.showPreview(uri: uri, reply: reply) })
    }
}
