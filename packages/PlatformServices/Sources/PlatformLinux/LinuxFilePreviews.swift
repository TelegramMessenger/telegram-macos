import Foundation
import PlatformServices

public protocol LinuxPreviewerBus: AnyObject {
    func showPreview(uri: String, reply: @escaping (Bool) -> Void)
    func hidePreview() -> Bool
    func observePreviewer(_ isVisible: @escaping (Bool) -> Void) -> PlatformObservation
}

public extension LinuxPreviewerBus {
    /// Whether dismissal was queued. Older hosts cannot dismiss the native window.
    func hidePreview() -> Bool { false }
}

public final class LinuxFilePreviews: PlatformFilePreviews {
    public typealias Deliver = (@escaping () -> Void) -> Void

    private let bus: LinuxPreviewerBus
    private let workspace: PlatformWorkspace
    private let deliver: Deliver
    private var observation: PlatformObservation?
    private var shown: (id: UInt64, preview: PlatformFilePreview)?
    private var lastID: UInt64 = 0
    private var isVisible = false

    public init(bus: LinuxPreviewerBus, workspace: PlatformWorkspace, deliver: @escaping Deliver = { DispatchQueue.main.async(execute: $0) }) {
        (self.bus, self.workspace, self.deliver) = (bus, workspace, deliver)
        observation = bus.observePreviewer { [weak self] isVisible in
            deliver { self?.visibilityChanged(isVisible) }
        }
    }

    public func show(_ preview: @escaping () -> PlatformFilePreview?) {
        deliver { if let preview = preview() { self.open(preview) } }
    }

    public func hide() {
        deliver {
            guard self.shown != nil else { return }
            if self.bus.hidePreview() { self.isVisible = false }
            self.finish()
        }
    }

    private func open(_ preview: PlatformFilePreview) {
        finish()
        guard let path = PortalWorkspace.localPath(preview.file, allowDirectory: false), let uri = LinuxFileThumbnails.uri(forPath: path) else {
            return preview.closed()
        }
        lastID += 1
        let id = lastID
        shown = (id, preview)
        bus.showPreview(uri: uri) { [weak self] isShown in
            guard !isShown else { return }
            self?.deliver { self?.reveal(id) }
        }
    }

    private func reveal(_ id: UInt64) {
        guard let shown, shown.id == id else { return }
        self.shown = nil
        workspace.activateFileViewerSelecting([shown.preview.file])
    }

    private func visibilityChanged(_ isVisible: Bool) {
        defer { self.isVisible = isVisible }
        if self.isVisible, !isVisible { finish() }
    }

    private func finish() {
        let preview = shown?.preview
        shown = nil
        preview?.closed()
    }
}
