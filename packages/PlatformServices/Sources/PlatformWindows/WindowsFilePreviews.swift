import Dispatch
import Foundation
import PlatformServices

public protocol WindowsFilePreviewBus: AnyObject {
    func showPreview(path: String, title: String, reply: @escaping (Bool) -> Void)
    func hidePreview()
    func observePreviewer(_ isVisible: @escaping (Bool) -> Void) -> PlatformObservation
}

public final class WindowsFilePreviews: PlatformFilePreviews {
    public typealias Deliver = (@escaping () -> Void) -> Void

    private let previews: DesktopFilePreviews

    public init(bus: WindowsFilePreviewBus, workspace: PlatformWorkspace, deliver: @escaping Deliver = { DispatchQueue.main.async(execute: $0) }) {
        previews = DesktopFilePreviews(workspace: workspace, deliver: deliver, observe: bus.observePreviewer,
            dismiss: { bus.hidePreview(); return true }, location: Self.location,
            present: { bus.showPreview(path: $0, title: WindowsText.sanitize($1), reply: $2) })
    }

    public func show(_ preview: @escaping () -> PlatformFilePreview?) { previews.show(preview) }
    public func hide() { previews.hide() }

    static func location(of url: URL) -> DesktopFilePreviews.Location? {
        guard !url.hasDirectoryPath,
              !url.absoluteString.contains("%00"),
              let raw = URLComponents(url: url, resolvingAgainstBaseURL: false),
              !raw.path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).contains(where: {
                  let segment = String($0)
                  return segment == "." || segment == ".."
              }),
              let path = WindowsFilePath.windowsPath(from: url),
              path.utf8.count > 3,
              !path.utf8.contains(127) else { return nil }
        if WindowsFilePath.isShareItem(path) { return .folder }
        return WindowsFilePath.isLocalItem(path) ? .previewer(path) : nil
    }
}
