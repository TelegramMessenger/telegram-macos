import AppKit
import InputDataUI
import LoomCore
import TelegramContext
import LoomUI
import SwiftSignalKit
import LoomAppKit; import FoundationUtils
import OnDeviceSpeech

@available(macOS 14.0, *)
private enum CutoutMedia {
    struct Previews {
        let plain: CGImage
        let outlined: CGImage
        let rect: CGRect
        let id = UUID().uuidString

        func image(named name: String) -> CGImage? {
            switch name {
            case "cutout:plain:\(id)": return plain
            case "cutout:outlined:\(id)": return outlined
            default: return nil
            }
        }

        private func dimensions(_ image: CGImage) -> Value {
            .record(["width": .int(image.width), "height": .int(image.height)])
        }

        var value: Value {
            .record([
                "id": .string(id),
                "x": .double(rect.minX), "y": .double(rect.minY),
                "w": .double(rect.width), "h": .double(rect.height),
                "plain": dimensions(plain), "outlined": dimensions(outlined),
                "time": .double(CACurrentMediaTime()),
            ])
        }
    }

    private final class Session {
        let photo: CGImage
        var previews: Previews?
        let recognition = MetaDisposable()
        var subject: TextRecognizing.Subject?
        var export: UUID?
        weak var screen: LoomScreenController?
        private weak var keyWindow: Window?
        private let keyOwner = NSObject()

        init(image: CGImage) {
            self.photo = image
        }

        deinit {
            recognition.dispose()
            keyWindow?.removeAllHandlers(for: keyOwner)
        }

        func installUndoKey(in window: Window?) {
            guard let window, keyWindow == nil else { return }
            keyWindow = window
            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                _ = self?.screen?.handle("undo")
                return .invoked
            }, with: keyOwner, for: .Z, priority: .modal, modifierFlags: [.command])
        }

        func stop() {
            recognition.set(nil)
            export = nil
            keyWindow?.removeAllHandlers(for: keyOwner)
            keyWindow = nil
        }

        func lift() {
            guard let view = screen?.loomView, let photo = view.element(id: "photo"),
                  let click = Platform.current.input.nativeEvent, click.window === view.window, click.type == .leftMouseUp else {
                _ = self.screen?.handle("lifted", [.string("ignored"), .null])
                return
            }
            let frame = view.rect(of: photo)
            let point = view.convert(click.locationInWindow, from: nil)
            guard frame.width > 0, frame.height > 0, frame.contains(point) else {
                _ = self.screen?.handle("lifted", [.string("ignored"), .null])
                return
            }
            let normalized = CGPoint(x: (point.x - frame.minX) / frame.width, y: 1 - (point.y - frame.minY) / frame.height)
            let signal = TextRecognizing.liftSubject(self.photo, at: normalized)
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
                    _ = self.screen?.handle("lifted", [.string("missing"), .null])
                    return
                }
                self.subject = subject
                self.previews = previews
                _ = self.screen?.handle("lifted", [.string("ready"), previews.value])
            }))
        }

        func prepare(cut: Bool, outlined: Bool) {
            recognition.set(nil)
            let request = UUID()
            export = request
            let photo = self.photo
            let subject = self.subject
            let preview = outlined ? previews?.outlined : previews?.plain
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
                    _ = self.screen?.handle("prepared", [output])
                }
            }
        }
    }

    static func state(image: CGImage, allowsWholeImage: Bool, hasOutputMenu: Bool) -> [String: Value] {
        [
            "photoWidth": .int(image.width), "photoHeight": .int(image.height),
            "allowsWholeImage": .bool(allowsWholeImage), "hasOutputMenu": .bool(hasOutputMenu),
        ]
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
    ) -> LoomScreenConfiguration {
        let session = Session(image: image)
        return LoomScreenConfiguration(state: state(image: image, allowsWholeImage: allowsWholeImage, hasOutputMenu: doneMenu != nil),
            images: LoomClosureImageSource(prefix: "cutout:") { name in
                name == "cutout:photo" ? image : session.previews?.image(named: name)
            }, modal: { [weak window] screen, interactions, size in
                session.screen = screen
                screen.onPublish = { [weak window, weak screen] value in
                    guard case let .record(event) = value else { return }
                    switch event["action"]?.asString {
                    case "appear":
                        TextRecognizing.prewarmSubjectLifting()
                        session.installUndoKey(in: window as? Window)
                        onPresented?()
                    case "lift":
                        session.lift()
                    case "discardSubject":
                        session.subject = nil
                        session.previews = nil
                    case "prepare":
                        session.prepare(cut: event["cut"]?.isTruthy == true, outlined: event["outlined"]?.isTruthy == true)
                    case "outputPrepared":
                        onOutputPrepared?(event["cut"]?.isTruthy == true)
                    case "preparationFailed":
                        onPreparationFailed?()
                    case "showOutputMenu":
                        guard let doneMenu, let (url, size) = output(event["output"] ?? .null),
                              let anchor = screen?.loomView?.popoverAnchor(id: "done"), let window = anchor.window else { return }
                        let items = doneMenu(url, size, { [weak screen] in _ = screen?.handle("destinationFinished") })
                        let point = anchor.convert(CGPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
                        guard !items.isEmpty, let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                        LoomMenuHost.present(items, event: event, for: anchor)
                    case "cancel":
                        onCancelled?()
                        session.stop()
                    default:
                        break
                    }
                }
                return LoomScreenModal(screen, modalInteractions: interactions, size: size)
            }, onResult: { result in
                if let (url, size) = output(result) { completion(url, size) }
            }, onClose: {
                session.stop()
                closeHandler()
            })
    }
}

extension ImageCanvasLoomScreens {
    static func cutout(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard #available(macOS 14, *), let image: CGImage = args.native("image"), let window: Window = args.native("window"),
              let completion: (URL, CGSize) -> Void = args.native("completion") else { return nil }
        var screen = CutoutMedia.make(image: image, window: window, allowsWholeImage: args.state["allowsWholeImage"] == .bool(true),
            doneMenu: args.native("doneMenu"), completion: completion, closeHandler: args.native("close") ?? {},
            onPresented: args.native("presented"), onCancelled: args.native("cancelled"),
            onOutputPrepared: args.native("prepared"), onPreparationFailed: args.native("failed"))
        screen.environment = EditImageCanvasLoomLibrary.environment(environment)
        return screen
    }
}
