import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TGUIKit
import TextRecognizing

@available(macOS 14.0, *)
enum EditImageCutoutLoomLibrary {
    struct Previews {
        let plain: CGImage
        let outlined: CGImage
        let rect: CGRect
        let id = UUID().uuidString

        private var plainName: String { "cutout:plain:\(id)" }
        private var outlinedName: String { "cutout:outlined:\(id)" }

        func image(named name: String) -> CGImage? {
            switch name {
            case plainName: return plain
            case outlinedName: return outlined
            default: return nil
            }
        }

        private func record(_ image: CGImage, name: String) -> Value {
            .record(["image": .string(name), "width": .int(image.width), "height": .int(image.height)])
        }

        var value: Value {
            .record([
                "x": .double(rect.minX), "y": .double(rect.minY),
                "w": .double(rect.width), "h": .double(rect.height),
                "plain": record(plain, name: plainName), "outlined": record(outlined, name: outlinedName),
                "time": .double(CACurrentMediaTime()),
            ])
        }
    }

    final class Images: LoomImageSource {
        let photo: CGImage
        var previews: Previews?

        init(photo: CGImage, previews: Previews? = nil) {
            self.photo = photo
            self.previews = previews
        }

        func handles(_ name: String) -> Bool {
            name.hasPrefix("cutout:")
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            switch name {
            case "cutout:photo":
                update(photo, false)
            case "cutout:checkerboard":
                let image = generateImage(size, opaque: true, scale: scale, rotatedContext: { size, context in
                    context.setFillColor(NSColor.black.cgColor)
                    context.fill(CGRect(origin: .zero, size: size))
                    context.setFillColor(NSColor.white.withAlphaComponent(0.17).cgColor)
                    let cell = size.width / 40
                    for row in 0..<40 {
                        for column in stride(from: row % 2, to: 40, by: 2) {
                            context.fill(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
                        }
                    }
                })
                update(image, false)
            default:
                update(previews?.image(named: name), false)
            }
            return nil
        }
    }

    struct Screen {
        let state: [String: Value]
        let meta: [String: Value]
        let libraries: LoomLibraries
        let images: Images
        let onResult: (Value) -> Void
        let onClose: () -> Void
    }

    private final class Session {
        let images: Images
        let recognition = MetaDisposable()
        var subject: TextRecognizing.Subject?
        var export: UUID?
        private weak var keyWindow: Window?
        private let keyOwner = NSObject()

        init(image: CGImage) {
            self.images = Images(photo: image)
        }

        deinit {
            recognition.dispose()
            keyWindow?.removeAllHandlers(for: keyOwner)
        }

        func installUndoKey(in window: Window?, call: LoomCall) {
            guard let window, keyWindow == nil else { return }
            keyWindow = window
            window.set(handler: { _ -> KeyHandlerResult in
                call.send("undo", [])
                return .invoked
            }, with: keyOwner, for: .Z, priority: .modal, modifierFlags: [.command])
        }

        func stop() {
            recognition.set(nil)
            export = nil
            keyWindow?.removeAllHandlers(for: keyOwner)
            keyWindow = nil
        }

        func lift(anchor: String, event: String, call: LoomCall) {
            guard let view = call.origin as? LoomView, let photo = view.element(id: anchor),
                  let click = NSApp.currentEvent, click.window === view.window, click.type == .leftMouseUp else {
                call.send(event, [.string("ignored"), .null])
                return
            }
            let frame = view.rect(of: photo)
            let point = view.convert(click.locationInWindow, from: nil)
            guard frame.width > 0, frame.height > 0, frame.contains(point) else {
                call.send(event, [.string("ignored"), .null])
                return
            }
            let normalized = CGPoint(x: (point.x - frame.minX) / frame.width, y: 1 - (point.y - frame.minY) / frame.height)
            let signal = TextRecognizing.liftSubject(images.photo, at: normalized)
            |> map { subject -> (TextRecognizing.Subject, Previews)? in
                guard let subject, let plain = subject.stickerImage(), let outlined = subject.stickerImage(outline: true) else {
                    return nil
                }
                return (subject, Previews(plain: plain, outlined: outlined, rect: subject.rect))
            }
            |> deliverOnMainQueue
            recognition.set(signal.start(next: { [weak self] result in
                guard let self else { return }
                guard let (subject, previews) = result else {
                    call.send(event, [.string("missing"), .null])
                    return
                }
                self.subject = subject
                self.images.previews = previews
                call.send(event, [.string("ready"), previews.value])
            }))
        }

        func prepare(cut: Bool, outlined: Bool, event: String, call: LoomCall) {
            recognition.set(nil)
            let request = UUID()
            export = request
            let photo = images.photo
            let subject = self.subject
            let preview = outlined ? images.previews?.outlined : images.previews?.plain
            Queue.concurrentDefaultQueue().async { [weak self] in
                let encoded: (data: Data, size: CGSize)?
                if cut {
                    if let subject, let preview, let data = subject.stickerData(outline: outlined) {
                        encoded = (data, preview.size)
                    } else {
                        encoded = nil
                    }
                } else {
                    encoded = stickerWebP(from: photo)
                }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("sticker_\(request.uuidString).webp")
                let output: Value
                if let encoded, (try? encoded.data.write(to: url, options: .atomic)) != nil {
                    output = .record(["url": .string(url.absoluteString), "width": .double(encoded.size.width), "height": .double(encoded.size.height)])
                } else {
                    output = .null
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.export == request else {
                        if output != .null { try? FileManager.default.removeItem(at: url) }
                        return
                    }
                    self.export = nil
                    call.send(event, [output])
                }
            }
        }
    }

    static func state(image: CGImage, size: CGSize, allowsWholeImage: Bool, hasOutputMenu: Bool) -> [String: Value] {
        [
            "width": .double(size.width), "height": .double(size.height),
            "photoWidth": .int(image.width), "photoHeight": .int(image.height),
            "allowsWholeImage": .bool(allowsWholeImage), "hasOutputMenu": .bool(hasOutputMenu),
        ]
    }

    static func meta(size: CGSize) -> [String: Value] {
        ["width": .double(size.width), "height": .double(size.height)]
    }

    static func contentSize(in windowSize: CGSize) -> CGSize {
        CGSize(width: max(113, windowSize.width - 80), height: max(169, windowSize.height - 80))
    }

    private static func output(_ value: Value) -> (URL, CGSize)? {
        guard case let .record(fields) = value,
              let address = fields["url"]?.asString, let url = URL(string: address), url.isFileURL,
              let width = fields["width"]?.asDouble, let height = fields["height"]?.asDouble else { return nil }
        return (url, CGSize(width: width, height: height))
    }

    static func make(
        image: CGImage,
        window: NSWindow,
        allowsWholeImage: Bool,
        doneMenu: ((URL, CGSize, @escaping () -> Void) -> [ContextMenuItem])?,
        completion: @escaping (URL, CGSize) -> Void,
        closeHandler: @escaping () -> Void,
        onPresented: (() -> Void)?,
        onCancelled: (() -> Void)?,
        onOutputPrepared: ((Bool) -> Void)?,
        onPreparationFailed: (() -> Void)?
    ) -> Screen {
        let session = Session(image: image)
        let libraries = LoomLibraries([LoomTelegramLibraries.imageCutout])
        libraries.implementAction("imageCutout.appear") { [weak window] _, call in
            TextRecognizing.prewarmSubjectLifting()
            session.installUndoKey(in: window as? Window, call: call)
            onPresented?()
        }
        libraries.implementAction("imageCutout.lift") { args, call in
            session.lift(anchor: args[0].text, event: args[1].text, call: call)
        }
        libraries.implementAction("imageCutout.discardSubject") { _, _ in
            session.subject = nil
            session.images.previews = nil
        }
        libraries.implementAction("imageCutout.prepare") { args, call in
            session.prepare(cut: args[0].isTruthy, outlined: args[1].isTruthy, event: args[2].text, call: call)
        }
        libraries.implementAction("imageCutout.outputPrepared") { args, _ in
            onOutputPrepared?(args[0].isTruthy)
        }
        libraries.implementAction("imageCutout.preparationFailed") { _, _ in
            onPreparationFailed?()
        }
        libraries.implementAction("imageCutout.showOutputMenu") { args, call in
            guard let doneMenu, let (url, size) = output(args[1]),
                  let view = call.origin as? LoomView,
                  let anchor = view.popoverAnchor(id: args[0].text), let window = anchor.window else { return }
            let closeEvent = args[2].text
            let items = doneMenu(url, size, { call.send(closeEvent, []) })
            let point = anchor.convert(CGPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
            guard !items.isEmpty, let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            ContextMenu.show(items: items, view: anchor, event: event)
        }
        libraries.implementAction("imageCutout.cancel") { _, _ in
            onCancelled?()
            session.stop()
        }
        let size = contentSize(in: window.contentView?.bounds.size ?? window.frame.size)
        return Screen(state: state(image: image, size: size, allowsWholeImage: allowsWholeImage, hasOutputMenu: doneMenu != nil),
                      meta: meta(size: size), libraries: libraries, images: session.images, onResult: { result in
            if let (url, size) = output(result) { completion(url, size) }
        }, onClose: {
            session.stop()
            closeHandler()
        })
    }
}
