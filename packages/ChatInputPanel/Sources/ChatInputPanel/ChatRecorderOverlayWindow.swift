import Cocoa; import MediaRecorder
import LoomAppKit; import LoomUI; import InputDataUI

enum ChatRecordingOverlayState: String { case voice, video, fixed }

final class ChatRecorderOverlayWindow: Window {
    private static let margin: CGFloat = 120

    private weak var parentHost: Window?
    private var isHoveringConvert = false

    init(parent: Window) {
        self.parentHost = parent
        super.init(contentRect: parent.frame.insetBy(dx: -ChatRecorderOverlayWindow.margin, dy: -ChatRecorderOverlayWindow.margin), styleMask: [.borderless], backing: .buffered, defer: false)
        self.colorSpace = nil
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isReleasedWhenClosed = false
        self.animationBehavior = .none
        self.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        self.level = parent.level
        self.appearance = parent.appearance
        self._canBecomeKey = false
        self._canBecomeMain = false
        self.contentView?.wantsLayer = true
        self.contentView?.layer?.masksToBounds = false
    }

    static func preview(at event: NSEvent) -> LoomView? {
        guard let source = event.window, let view = VideoRecorderPresentationHooks.shared.currentModal()?.screen.loomView, let window = view.window else { return nil }
        let point = window.convertPoint(fromScreen: source.convertPoint(toScreen: event.locationInWindow))
        return view.bounds.contains(view.convert(point, from: nil)) ? view : nil
    }

    public func attach() {
        guard let parent = self.parentHost else { return }
        self.updateFrame()
        if self.parent !== parent { parent.addChildWindow(self, ordered: .above) }
    }

    func detach() {
        isHoveringConvert = false
        self.parentHost?.removeChildWindow(self)
        self.orderOut(nil)
    }

    func updateConvertTooltip(at location: NSPoint, from source: NSWindow, presenter: LoomView?) {
        guard let contentView, let parent, source === self || source === parent,
              let presenter, presenter.window === self, let convertControl = presenter.element(id: "transcribe") else {
            isHoveringConvert = false
            return
        }
        let point = presenter.convert(convert(location, fromWindow: source), from: contentView)
        let frame = presenter.rect(of: convertControl)
        let isInside = frame.contains(point)
        guard isInside != isHoveringConvert else { return }
        isHoveringConvert = isInside
        if isInside {
            LoomTooltip.show(at: .init(view: presenter, rect: frame), text: L.chat.inputDictationStart, alignment: .left)
        }
    }

    func updateFrame() {
        guard let parent = self.parentHost else { return }
        let frame = parent.frame.insetBy(dx: -ChatRecorderOverlayWindow.margin, dy: -ChatRecorderOverlayWindow.margin)
        if self.frame != frame { self.setFrame(frame, display: false) }
    }

    func convert(_ point: NSPoint, fromWindow window: NSWindow) -> NSPoint {
        guard let contentView = self.contentView else { return point }
        return contentView.convert(self.convertPoint(fromScreen: window.convertPoint(toScreen: point)), from: nil)
    }
}
