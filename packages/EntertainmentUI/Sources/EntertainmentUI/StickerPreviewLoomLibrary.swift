import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramMediaUtils
import TGUIKit

public enum StickerPreviewLoomLibrary {
    public typealias Target = (QuickPreviewMedia, NSView?)

    struct Screen {
        let state: [String: Value]
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
    }

    public static func present(_ source: ModalPreviewProtocol, window: Window, context: any AccountContextProtocol, initial seed: Target? = nil, tracksPress: Bool = true) -> Bool {
        guard window.isKeyWindow,
              let initial = seed ?? source.fileAtLocationInWindow(window.mouseLocationOutsideOfEventStream),
              let environment = (context as? LoomUIContextProviding)?.loomUI else { return false }

        let size = PreviewModalController.previewSize(in: context.window)
        let session = tracksPress ? Gesture(window: window, targetAtPointer: { [weak window] in
            guard let window else { return nil }
            return source.fileAtLocationInWindow(window.mouseLocationOutsideOfEventStream)
        }) : nil
        let preview = make(context: context, initial: initial.0, size: size, gesture: session)
        guard let screen = stickerPreviewLoomScreen(context: context, environment: environment, preview: preview, onResult: { result in
            session?.finish(scaleToTarget: result.isTruthy)
        }) else { return false }

        let modal = PreviewModalController(size: size, loomContent: screen, tracksPress: tracksPress)
        session?.modal = modal
        modal.stopTracking = { [weak session] in session?.stop() }
        let animation: ModalAnimationType
        if let view = initial.1, let windowContent = window.contentView {
            var rect = view.convert(view.bounds, to: nil)
            rect.origin.y = windowContent.frame.maxY - rect.maxY
            animation = .scaleFrom(rect)
        } else {
            animation = .bottomToCenter
        }
        showModal(with: modal, for: window, animationType: animation)
        return true
    }

    static func make(context: any AccountContextProtocol, initial: QuickPreviewMedia, size: NSSize, gesture: Gesture? = nil) -> Screen {
        let libraries = LoomLibraries([LoomTelegramLibraries.quickPreview])
        let preview = PreviewMedia(context: context, media: initial, size: size)
        libraries.implementAction("quickPreview.track") { [weak gesture] args, call in
            guard let gesture, args.count == 2, let view = call.origin as? LoomView else { return }
            gesture.track(preview: preview, dragEvent: args[0].text, releaseEvent: args[1].text) { [weak view] event, values in
                view?.handle(event, values)
            }
        }
        return Screen(
            state: ["hasInitialMedia": .bool(true), "width": .double(Double(size.width)), "height": .double(Double(size.height))],
            libraries: libraries,
            media: { element, _ in element.style.image.hasPrefix("quickPreview:") ? preview : nil }
        )
    }

    final class Gesture: NSObject {
        weak var modal: PreviewModalController?
        private weak var window: Window?
        private let targetAtPointer: () -> Target?
        private var releaseRect: NSRect?
        private weak var preview: PreviewMedia?

        init(window: Window, targetAtPointer: @escaping () -> Target?) {
            self.window = window
            self.targetAtPointer = targetAtPointer
        }

        deinit {
            stop()
        }

        fileprivate func track(preview: PreviewMedia, dragEvent: String, releaseEvent: String, send: @escaping (String, [Value]) -> Void) {
            guard self.preview == nil, let window else { return }
            self.preview = preview
            window.set(mouseHandler: { [weak self, weak preview] _ in
                guard let self, let preview else { return .rejected }
                let next = self.targetAtPointer().map { preview.select($0.0) } ?? .null
                send(dragEvent, [next])
                return .invoked
            }, with: self, for: .leftMouseDragged, priority: .supreme)

            window.set(mouseHandler: { [weak self] _ in
                guard let self else { return .rejected }
                self.stop()
                if let target = self.targetAtPointer()?.1,
                   let background = self.modal?.modal?.containerView.superview {
                    self.releaseRect = target.convert(target.bounds, to: background)
                }
                send(releaseEvent, [.bool(self.releaseRect != nil)])
                return .invoked
            }, with: self, for: .leftMouseUp, priority: .supreme)
        }

        func stop() {
            window?.removeAllHandlers(for: self)
        }

        func finish(scaleToTarget: Bool) {
            if scaleToTarget, let releaseRect, let content = preview?.landingView, !content.bounds.isEmpty {
                modal?.close(animationType: .scaleToRect(releaseRect, content))
            } else {
                modal?.close()
            }
        }
    }

    fileprivate final class PreviewMedia: LoomNativeControl {
        private let surface: PreviewModalView
        private let context: any AccountContextProtocol
        private var media: QuickPreviewMedia
        private var revision = 0
        private var displayedRevision: Int?

        init(context: any AccountContextProtocol, media: QuickPreviewMedia, size: NSSize) {
            self.context = context
            self.media = media
            self.surface = PreviewModalView(frame: NSRect(origin: .zero, size: size))
        }

        var view: NSView { surface }
        var landingView: NSView { surface.contentView?.getContentView() ?? surface }

        func select(_ media: QuickPreviewMedia) -> Value {
            if self.media != media {
                self.media = media
                revision += 1
            }
            return .int(revision)
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            guard element.style.image == "quickPreview:\(revision)", displayedRevision != revision else { return }
            surface.update(with: media, context: context, animated: displayedRevision != nil)
            displayedRevision = revision
        }
    }
}
