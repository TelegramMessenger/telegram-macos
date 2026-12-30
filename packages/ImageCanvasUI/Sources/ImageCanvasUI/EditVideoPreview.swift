import Foundation; import PlatformServices
import AppAnalytics
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme

enum EditVideoCropImages {
    private static func source(_ still: LoomPixelImage) -> LoomImageSource {
        let prefix = "videoCrop:still:"
        var oriented: (name: String, image: LoomPixelImage?)?
        return LoomChainedImageSource(.prefix(prefix), fallback: nil, localTransforms: { _ in true }) { name, _, _, _, update in
            if oriented?.name != name {
                let parts = name.dropFirst(prefix.count).split(separator: ":")
                guard parts.count == 2, let degrees = Int(parts[0]) else {
                    update(nil, false)
                    return nil
                }
                let image = EditVideoRenderer.orient(EditVideoRenderer.picture(still), EditVideoOrientation(degrees: degrees, mirrored: parts[1] == "1"))
                oriented = (name, EditVideoRenderer.renderer.image(image, in: image.extent)?.cgImage)
            }
            update(oriented?.image, false)
            return nil
        }
    }

    static func value(_ crop: CGRect?) -> Value {
        crop.map { Value.record(["x": .double($0.origin.x), "y": .double($0.origin.y), "w": .double($0.size.width), "h": .double($0.size.height)]) } ?? .null
    }

    static func crop(_ value: Value?) -> CGRect? {
        guard case let .record(r)? = value, let x = r["x"]?.asDouble, let y = r["y"]?.asDouble, let w = r["w"]?.asDouble, let h = r["h"]?.asDouble else {
            return nil
        }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    static func preview(_ still: LoomPixelImage, orientation: EditVideoOrientation, crop: CGRect?, completion: @escaping (EditVideoOrientation, CGRect?) -> Void) -> EditVideoPreview {
        EditVideoPreview(images: source(still), state: ["stillWidth": .int(still.width), "stillHeight": .int(still.height),
            "degrees": .int(orientation.degrees), "mirrored": .bool(orientation.mirrored), "selection": value(crop)]) { result in
            guard case let .record(r) = result else { return }
            let orientation = EditVideoOrientation(degrees: r["degrees"]?.asInt ?? 0, mirrored: r["mirrored"]?.isTruthy ?? false)
            completion(orientation, Self.crop(r["crop"]))
        }
    }
}

func makeMediaEditor(_ id: String, context: (any AccountContextProtocol)? = nil, state: [String: Value], host: LoomScreenLibrary, analytics: AnalyticsContext?, onResult: ((Value) -> Void)? = nil) -> LoomPresentable? {
    let appearance = darkAppearance
    guard let base = InputDataUIHooks.loomEnvironment(appearance) else { return nil }
    return LoomScreens.controller(id, environment: EditImageCanvasLoomLibrary.environment(base), account: context, state: state,
        native: ["host": host, "presentation": appearance, "analyticsContext": analytics as Any], onResult: onResult)
}

func editorSize(_ size: CGSize) -> [String: Value] {
    ["width": .double(Double(size.width)), "height": .double(Double(size.height))]
}

final class EditVideoWindowAttachment {
    private(set) weak var window: HandlerWindow?
    private var observer: NSObjectProtocol?

    deinit { detach() }

    static func size(for window: PlatformWindow?) -> NSSize? {
        guard let size = window?.contentHost?.frame.size, size.width > 80, size.height > 80 else { return nil }
        return NSMakeSize(size.width - 80, size.height - 80)
    }

    func attach(
        _ window: HandlerWindow?,
        modal: @escaping () -> LoomScreenModal?,
        onResize: (() -> Void)? = nil,
        onAttach: ((HandlerWindow, AnyObject) -> Void)? = nil
    ) {
        if self.window === window { return }
        detach()
        guard let window else { return }
        self.window = window
        func applyResize(_ window: HandlerWindow) {
            guard let size = Self.size(for: window) else { return }
            modal()?.modal?.resize(to: size, animated: false)
        }
        applyResize(window)
        observer = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidResize), object: window, queue: .main) { [weak window] _ in
            guard let window else { return }
            applyResize(window)
            onResize?()
        }
        onAttach?(window, self)
    }

    func detach() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        window?.removeAllHandlers(for: self)
        window = nil
    }
}

final class EditVideoPreview: LoomScreenLibrary {
    let images: LoomImageSource, state: [String: Value]
    private let render: ((Value) -> Void)?, completion: (Value) -> Void
    private let attachment = EditVideoWindowAttachment()

    init(images: LoomImageSource, state: [String: Value], render: ((Value) -> Void)? = nil, completion: @escaping (Value) -> Void) {
        (self.images, self.state, self.render, self.completion) = (images, state, render, completion)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = images
        screen.state.merge(state) { $1 }
    }

    func attach(_ screen: LoomScreenController) {
        screen.onPublish = render
        screen.hostModal?.onAppear = { [weak self, weak screen] modal in
            self?.attachment.attach(modal.window, modal: { [weak modal] in modal }) { window, owner in
                guard self?.render == nil else { return }
                window.set(.R, [.command], with: owner, priority: .modal) { [weak screen] _ in
                    guard let screen, screen.loomView?.isHiddenOrHasHiddenAncestor == false else { return .invokeNext }
                    return screen.handle("rotate") == true ? .invoked : .rejected
                }
            }
        }
    }

    func finish(_ result: Value) { completion(result) }
    func close() { attachment.detach() }
}
