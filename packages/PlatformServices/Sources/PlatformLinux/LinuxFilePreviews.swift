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

public final class LinuxFilePreviews: PlatformFilePreviews {
    public typealias Deliver = (@escaping () -> Void) -> Void

    private let previews: DesktopFilePreviews

    public init(bus: LinuxPreviewerBus, workspace: PlatformWorkspace, deliver: @escaping Deliver = { DispatchQueue.main.async(execute: $0) }) {
        previews = DesktopFilePreviews(workspace: workspace, deliver: deliver, observe: bus.observePreviewer,
            dismiss: bus.hidePreview,
            location: { PortalWorkspace.localPath($0, allowDirectory: false).flatMap(LinuxFileThumbnails.uri(forPath:)).map { .previewer($0) } },
            present: { uri, _, reply in bus.showPreview(uri: uri, reply: reply) })
    }

    public func show(_ preview: @escaping () -> PlatformFilePreview?) { previews.show(preview) }
    public func hide() { previews.hide() }
}
