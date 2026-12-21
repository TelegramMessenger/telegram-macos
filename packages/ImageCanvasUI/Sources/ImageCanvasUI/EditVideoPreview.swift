import AppAnalytics
import Cocoa
import CoreImage
import InputDataUI
import LoomCore
import LoomUI
import LoomAppKit

enum EditVideoCropImages {
    private static func source(_ still: CGImage) -> LoomImageSource {
        let prefix = "videoCrop:still:"
        var oriented: (name: String, image: CGImage?)?
        return LoomChainedImageSource(.prefix(prefix), fallback: nil, localTransforms: { _ in true }) { name, _, _, _, update in
            if oriented?.name != name {
                let parts = name.dropFirst(prefix.count).split(separator: ":")
                guard parts.count == 2, let degrees = Int(parts[0]) else {
                    update(nil, false)
                    return nil
                }
                let image = EditVideoRenderer.orient(CIImage(cgImage: still), EditVideoOrientation(degrees: degrees, mirrored: parts[1] == "1"))
                oriented = (name, EditVideoRenderer.context.createCGImage(image, from: image.extent))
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

    static func make(
        still: CGImage,
        orientation: EditVideoOrientation,
        crop: CGRect?,
        analyticsContext: AnalyticsContext?,
        size: NSSize? = nil,
        completion: @escaping (EditVideoOrientation, CGRect?) -> Void
    ) -> LoomScreenConfiguration {
        return EditVideoWindowAttachment.preview(
            images: source(still), size: size, analyticsContext: analyticsContext,
            state: ["stillWidth": .int(still.width), "stillHeight": .int(still.height),
                    "degrees": .int(orientation.degrees), "mirrored": .bool(orientation.mirrored), "selection": value(crop)],
            onResult: { result in
                guard case let .record(r) = result else { return }
                let orientation = EditVideoOrientation(degrees: r["degrees"]?.asInt ?? 0, mirrored: r["mirrored"]?.isTruthy ?? false)
                completion(orientation, Self.crop(r["crop"]))
            }
        )
    }
}

func makeEditVideoModal(
    analyticsContext: AnalyticsContext?,
    attach: @escaping (LoomScreenController, LoomScreenModal) -> Void
) -> (LoomScreenController, ModalInteractions?, NSSize) -> LoomScreenModal {
    { screen, interactions, size in
        let modal = LoomScreenModal(screen, modalInteractions: interactions, size: size)
        screen.analyticsContext = analyticsContext
        modal.analyticsContext = analyticsContext
        attach(screen, modal)
        return modal
    }
}

func editorSizeMeta(_ size: CGSize) -> [String: Value] {
    ["width": .double(Double(size.width)), "height": .double(Double(size.height))]
}

final class EditVideoWindowAttachment {
    private(set) weak var window: Window?
    private var observer: NSObjectProtocol?
    let keyOwner = NSObject()

    deinit { detach() }

    static func preview(images: LoomImageSource, size: CGSize?, analyticsContext: AnalyticsContext?, state: [String: Value], render: ((Value) -> Void)? = nil, onResult: @escaping (Value) -> Void) -> LoomScreenConfiguration {
        let attachment = EditVideoWindowAttachment()
        let dimensions = editorSizeMeta(size ?? NSMakeSize(720, 600))
        let modal = makeEditVideoModal(analyticsContext: analyticsContext) { screen, modal in
            screen.onPublish = render
            modal.onAppear = { [weak modal, weak screen] appeared in
                attachment.attach(appeared.window ?? appeared.modal?.window, modal: { modal }) { window, owner in
                    guard render == nil else { return }
                    window.set(handler: { [weak screen] _ in
                        screen?.handle("rotate") == true ? .invoked : .rejected
                    }, with: owner, for: .R, priority: .modal, modifierFlags: [.command])
                }
            }
        }
        return LoomScreenConfiguration(state: dimensions.merging(state) { _, value in value }, images: images, modal: modal, meta: dimensions, onResult: onResult, onClose: attachment.detach)
    }

    static func size(for window: NSWindow?) -> NSSize? {
        guard let size = window?.contentView?.frame.size, size.width > 80, size.height > 80 else { return nil }
        return NSMakeSize(size.width - 80, size.height - 80)
    }

    func attach(
        _ window: Window?,
        modal: @escaping () -> LoomScreenModal?,
        onResize: (() -> Void)? = nil,
        onAttach: ((Window, NSObject) -> Void)? = nil
    ) {
        if self.window === window { return }
        detach()
        guard let window else { return }
        self.window = window
        func applyResize(_ window: Window) {
            guard let size = Self.size(for: window) else { return }
            modal()?.modal?.resize(to: size, animated: false)
        }
        applyResize(window)
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak window] _ in
            guard let window else { return }
            applyResize(window)
            onResize?()
        }
        onAttach?(window, keyOwner)
    }

    func detach() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        window?.removeAllHandlers(for: keyOwner)
        window = nil
    }
}
