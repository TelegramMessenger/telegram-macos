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

    private struct Active {
        let id: UInt64
        let preview: PlatformFilePreview
        var accepted: Bool
    }

    private let bus: WindowsFilePreviewBus
    private let workspace: PlatformWorkspace
    private let deliver: Deliver
    private var observation: PlatformObservation?
    private var shown: Active?
    private var lastID: UInt64 = 0
    private var isVisible = false

    public init(
        bus: WindowsFilePreviewBus,
        workspace: PlatformWorkspace,
        deliver: @escaping Deliver = { DispatchQueue.main.async(execute: $0) }
    ) {
        (self.bus, self.workspace, self.deliver) = (bus, workspace, deliver)
        observation = bus.observePreviewer { [weak self] isVisible in
            deliver { self?.visibilityChanged(isVisible) }
        }
    }

    deinit {
        observation?.cancel()
    }

    public func show(_ preview: @escaping () -> PlatformFilePreview?) {
        deliver { [weak self] in
            guard let self, let preview = preview() else { return }
            self.open(preview)
        }
    }

    public func hide() {
        deliver { [weak self] in self?.closeActive(notifyBus: true) }
    }

    private func open(_ preview: PlatformFilePreview) {
        guard let path = Self.localFilePath(for: preview.file) else {
            closeActive(notifyBus: true)
            preview.closed()
            return
        }
        closeActive(notifyBus: false)
        lastID += 1
        let id = lastID
        shown = Active(id: id, preview: preview, accepted: false)
        bus.showPreview(path: path, title: WindowsSearchIndex.sanitizeText(preview.title)) { [weak self] isShown in
            self?.deliver { self?.replied(id, isShown: isShown) }
        }
    }

    private func replied(_ id: UInt64, isShown: Bool) {
        guard var active = shown, active.id == id, !active.accepted else { return }
        if isShown {
            active.accepted = true
            shown = active
        } else {
            shown = nil
            workspace.activateFileViewerSelecting([active.preview.file])
        }
    }

    private func visibilityChanged(_ isVisible: Bool) {
        defer { self.isVisible = isVisible }
        if self.isVisible, !isVisible {
            closeActive(notifyBus: false)
        }
    }

    private func closeActive(notifyBus: Bool) {
        let preview = shown?.preview
        let shouldHide = notifyBus && (preview != nil || isVisible)
        shown = nil
        if shouldHide {
            bus.hidePreview()
        }
        preview?.closed()
    }

    static func localFilePath(for url: URL) -> String? {
        guard !url.hasDirectoryPath,
              !url.absoluteString.contains("%00"),
              let raw = URLComponents(url: url, resolvingAgainstBaseURL: false),
              !raw.path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).contains(where: {
                  let segment = String($0)
                  return segment == "." || segment == ".."
              }),
              let path = WindowsFilePath.windowsPath(from: url),
              path.utf8.count > 3,
              !path.utf8.contains(127),
              WindowsFilePath.isLocalItem(path) else { return nil }
        return path
    }
}
