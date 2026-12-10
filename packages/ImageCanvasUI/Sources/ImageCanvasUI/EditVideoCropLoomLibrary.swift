import AppAnalytics
import Cocoa
import CoreImage
import InputDataUI
import LoomCore
import LoomUI
import TGUIKit

final class EditVideoCropImages: LoomImageSource {
    static let prefix = "videoCrop:still:"

    private let still: CGImage
    private var oriented: (name: String, image: CGImage?)?

    init(still: CGImage) {
        self.still = still
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(EditVideoCropImages.prefix)
    }

    func appliesTransforms(_ name: String) -> Bool {
        handles(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(image(name), false)
        return nil
    }

    private func image(_ name: String) -> CGImage? {
        if let oriented, oriented.name == name {
            return oriented.image
        }
        let parts = name.dropFirst(EditVideoCropImages.prefix.count).split(separator: ":")
        guard parts.count == 2, let degrees = Int(parts[0]) else { return nil }
        let image = EditVideoRenderer.orient(CIImage(cgImage: still), EditVideoOrientation(degrees: degrees, mirrored: parts[1] == "1"))
        let rendered = EditVideoRenderer.context.createCGImage(image, from: image.extent)
        oriented = (name, rendered)
        return rendered
    }
}

final class EditVideoCropSession {
    weak var screen: LoomScreenController?
    weak var modal: LoomModalController?
    private weak var attachedWindow: Window?
    private var resizeObserver: NSObjectProtocol?
    private let keyOwner = NSObject()

    deinit {
        detach()
    }

    func attach(_ window: Window?) {
        if attachedWindow === window { return }
        detach()
        guard let window else { return }
        attachedWindow = window
        resize(window)
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self, weak window] _ in
            guard let self, let window else { return }
            self.resize(window)
        }
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let screen = self?.screen else { return .rejected }
            return screen.handle("rotate") ? .invoked : .rejected
        }, with: keyOwner, for: .R, priority: .modal, modifierFlags: [.command])
    }

    private func resize(_ window: Window) {
        guard let modal, let size = window.contentView?.frame.size, size.width > 80, size.height > 80 else { return }
        modal.modal?.resize(with: NSMakeSize(size.width - 80, size.height - 80), animated: false)
    }

    func detach() {
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        resizeObserver = nil
        attachedWindow?.removeAllHandlers(for: keyOwner)
        attachedWindow = nil
    }
}

enum EditVideoCropLoomLibrary {
    struct Screen {
        let state: [String: Value]
        let images: EditVideoCropImages
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        let meta: [String: Value]
        let onResult: (Value) -> Void
        let onClose: () -> Void
        let session: EditVideoCropSession
    }

    static func value(_ crop: CGRect?) -> Value {
        guard let crop else { return .null }
        return .record([
            "x": .double(Double(crop.origin.x)),
            "y": .double(Double(crop.origin.y)),
            "w": .double(Double(crop.size.width)),
            "h": .double(Double(crop.size.height)),
        ])
    }

    static func crop(_ value: Value?) -> CGRect? {
        guard case let .record(r)? = value, let x = r["x"]?.asDouble, let y = r["y"]?.asDouble, let w = r["w"]?.asDouble, let h = r["h"]?.asDouble else {
            return nil
        }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    static func initialModalSize() -> NSSize {
        if let size = (NSApp.keyWindow ?? NSApp.mainWindow)?.contentView?.frame.size, size.width > 80, size.height > 80 {
            return NSMakeSize(size.width - 80, size.height - 80)
        }
        return NSMakeSize(720, 600)
    }

    static func make(
        still: CGImage,
        orientation: EditVideoOrientation,
        crop: CGRect?,
        analyticsContext: AnalyticsContext?,
        size: NSSize? = nil,
        completion: @escaping (EditVideoOrientation, CGRect?) -> Void
    ) -> Screen {
        let session = EditVideoCropSession()

        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, modalSize in
            let modal = LoomModalController(screen, modalInteractions: interactions, size: modalSize)
            screen.analyticsContext = analyticsContext
            modal.analyticsContext = analyticsContext
            session.screen = screen
            session.modal = modal
            modal.onAppear = { [weak session] modal in
                session?.attach(modal.modal?.window)
            }
            return modal
        }

        let modalSize = size ?? initialModalSize()
        return Screen(
            state: [
                "width": .int(Int(modalSize.width)),
                "height": .int(Int(modalSize.height)),
                "stillWidth": .int(still.width),
                "stillHeight": .int(still.height),
                "degrees": .int(orientation.degrees),
                "mirrored": .bool(orientation.mirrored),
                "selection": value(crop),
            ],
            images: EditVideoCropImages(still: still),
            modal: modal,
            meta: [
                "width": .double(Double(modalSize.width)),
                "height": .double(Double(modalSize.height)),
            ],
            onResult: { result in
                guard case let .record(r) = result else { return }
                let orientation = EditVideoOrientation(degrees: r["degrees"]?.asInt ?? 0, mirrored: r["mirrored"]?.isTruthy ?? false)
                completion(orientation, EditVideoCropLoomLibrary.crop(r["crop"]))
            },
            onClose: {
                session.detach()
            },
            session: session
        )
    }
}
