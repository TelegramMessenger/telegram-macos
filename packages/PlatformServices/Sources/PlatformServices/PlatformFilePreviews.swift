import Foundation

public struct PlatformFilePreview {
    public let file: URL
    public let original: URL
    public let title: String
    public let sourceFrame: () -> CGRect
    public let sourceImage: () -> PlatformImage?
    public let closed: () -> Void
    private let opens: Bool
    private let refused: (() -> Void)?

    public init(file: URL, original: URL? = nil, title: String, sourceFrame: @escaping () -> CGRect = { CGRect() }, sourceImage: @escaping () -> PlatformImage? = { nil },
                closed: @escaping () -> Void = {}, refused: (() -> Void)? = nil, opens: Bool = false) {
        (self.file, self.original, self.title) = (file, original ?? file, title)
        (self.sourceFrame, self.sourceImage, self.closed, self.refused, self.opens) = (sourceFrame, sourceImage, closed, refused, opens)
    }

    public func showInFolder(_ workspace: PlatformWorkspace) { refused?() ?? (opens && (try? FileManager.default.attributesOfItem(atPath: original.path))?[.type] as? FileAttributeType == .typeRegular && workspace.openDocument(original) ? () : workspace.activateFileViewerSelecting([original])) }
}

public protocol PlatformFilePreviews: AnyObject {
    func show(_ preview: @escaping () -> PlatformFilePreview?)
    func hide()
}

public final class DesktopFilePreviews: PlatformFilePreviews {
    public typealias Deliver = (@escaping () -> Void) -> Void
    package enum Location { case previewer(String), folder }

    private let workspace: PlatformWorkspace
    private let deliver: Deliver
    private let location: (URL) -> Location?
    private let present: (String, String, @escaping (Bool) -> Void) -> Void
    private let dismiss: () -> Bool
    private var observation: PlatformObservation?
    private var shown: PlatformFilePreview?
    private var request: UInt64 = 0
    private var isVisible = false

    package init(workspace: PlatformWorkspace, deliver: @escaping Deliver,
                 observe: (@escaping (Bool) -> Void) -> PlatformObservation, dismiss: @escaping () -> Bool,
                 location: @escaping (URL) -> Location?, present: @escaping (String, String, @escaping (Bool) -> Void) -> Void) {
        (self.workspace, self.deliver, self.location, self.present, self.dismiss) = (workspace, deliver, location, present, dismiss)
        observation = observe { [weak self] visible in
            deliver { self?.visibilityChanged(visible) }
        }
    }

    deinit { observation?.cancel() }

    public func show(_ preview: @escaping () -> PlatformFilePreview?) {
        deliver { [weak self] in
            guard let self, let preview = preview() else { return }
            self.open(preview)
        }
    }

    public func hide() {
        deliver { [weak self] in self?.finish(hideWindow: true) }
    }

    private func open(_ preview: PlatformFilePreview) {
        let place = location(preview.file)
        guard case let .previewer(path) = place else {
            finish(hideWindow: true)
            return place == nil ? preview.closed() : preview.showInFolder(workspace)
        }
        finish()
        shown = preview
        request += 1
        present(path, preview.title) { [weak self, request] accepted in
            self?.deliver { self?.replied(to: request, accepted: accepted) }
        }
    }

    private func replied(to id: UInt64, accepted: Bool) {
        guard let shown, request == id else { return }
        request += 1
        if !accepted {
            self.shown = nil
            shown.showInFolder(workspace)
        }
    }

    private func visibilityChanged(_ visible: Bool) {
        let closed = isVisible && !visible
        isVisible = visible
        if closed { finish() }
    }

    private func finish(hideWindow: Bool = false) {
        guard let shown else { return }
        self.shown = nil
        if hideWindow, dismiss() { isVisible = false }
        shown.closed()
    }
}
