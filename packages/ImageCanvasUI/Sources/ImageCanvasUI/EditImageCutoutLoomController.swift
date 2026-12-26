import Foundation; import PlatformServices
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import OnDeviceSpeech

#if os(macOS)
var canLiftSubjects: Bool { if #available(macOS 14.0, *) { return true } else { return false } }
#else
let canLiftSubjects = false
#endif

public final class ImageCutout: LoomScreenLibrary {
    private struct Previews {
        let plain: LoomPixelImage
        let outlined: LoomPixelImage
        let rect: CGRect
        let id = UUID().uuidString

        func image(named name: String) -> LoomPixelImage? {
            switch name {
            case "cutout:plain:\(id)": return plain
            case "cutout:outlined:\(id)": return outlined
            default: return nil
            }
        }

        private func dimensions(_ image: LoomPixelImage) -> Value {
            .record(["width": .int(image.width), "height": .int(image.height)])
        }

        var value: Value {
            .record([
                "id": .string(id),
                "x": .double(rect.minX), "y": .double(rect.minY),
                "w": .double(rect.width), "h": .double(rect.height),
                "plain": dimensions(plain), "outlined": dimensions(outlined),
                "time": .double(PlatformClock.now),
            ])
        }
    }

    public var doneMenu: ((URL, CGSize, @escaping () -> Void) -> [ContextMenuItem])?
    public var presented, cancelled, failed: (() -> Void)?
    public var prepared: ((Bool) -> Void)?
    private let photo: LoomPixelImage
    private let completion: (URL, CGSize) -> Void
    private var previews: Previews?
    private let recognition = MetaDisposable()
    private var subjectData: ((Bool) -> Data?)?
    private var export: UUID?
    private weak var screen: LoomScreenController?
    private weak var window: HandlerWindow?
    private weak var keyWindow: HandlerWindow?

    public init(_ photo: LoomPixelImage, window: HandlerWindow, completion: @escaping (URL, CGSize) -> Void) {
        (self.photo, self.window, self.completion) = (photo, window, completion)
    }

    deinit {
        recognition.dispose()
        keyWindow?.removeAllHandlers(for: self)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.environment = screen.environment.map(EditImageCanvasLoomLibrary.environment)
        screen.state["photoWidth"] = .int(photo.width)
        screen.state["photoHeight"] = .int(photo.height)
        screen.state["canCutOut"] = .bool(canLiftSubjects)
        screen.state["hasOutputMenu"] = .bool(doneMenu != nil)
        screen.images = LoomClosureImageSource(prefix: "cutout:") { [weak self] name in
            name == "cutout:photo" ? self?.photo : self?.previews?.image(named: name)
        }
    }

    public func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.onPublish = { [weak self] value in
            guard let self, case let .record(event) = value else { return }
            switch event["action"]?.asString {
            case "appear":
                if #available(macOS 14.0, *) { TextRecognizing.prewarmSubjectLifting() }
                installUndoKey(in: window)
                presented?()
            case "lift": if #available(macOS 14.0, *) { lift() }
            case "discardSubject": (subjectData, previews) = (nil, nil)
            case "prepare": prepare(cut: event["cut"]?.isTruthy == true, outlined: event["outlined"]?.isTruthy == true)
            case "outputPrepared": prepared?(event["cut"]?.isTruthy == true)
            case "preparationFailed": failed?()
            case "showOutputMenu": showOutputMenu(event["output"] ?? .null)
            case "cancel":
                cancelled?()
                stop()
            default: break
            }
        }
    }

    public func finish(_ result: Value) {
        if let (url, size) = Self.output(result) { completion(url, size) }
    }

    public func close() { stop() }

    private func showOutputMenu(_ output: Value) {
        guard let doneMenu, let (url, size) = Self.output(output),
              let anchor = screen?.loomView?.popoverAnchor(id: "done"), let window = anchor.hostWindow else { return }
        let items = doneMenu(url, size, { [weak screen] in _ = screen?.handle("destinationFinished") })
        let bounds = (anchor as PlatformHost).bounds, point = anchor.point(CGPoint(x: bounds.midX, y: bounds.midY), toHost: nil)
        guard !items.isEmpty, let event = Platform.current.input.pointerEvent(.mouseDown, at: point, in: window) else { return }
        LoomMenuHost.present(items, event: event, for: anchor)
    }

    private func installUndoKey(in window: HandlerWindow?) {
        guard let window, keyWindow == nil else { return }
        keyWindow = window
        window.set(.Z, [.command], with: self, priority: .modal) { [weak self] _ in
            _ = self?.screen?.handle("undo")
            return .invoked
        }
    }

    private func stop() {
        recognition.set(nil)
        export = nil
        keyWindow?.removeAllHandlers(for: self)
        keyWindow = nil
    }

    @available(macOS 14.0, *)
    private func lift() {
        guard let view = screen?.loomView, let photo = view.element(id: "photo"),
              let click = Platform.current.input.currentEvent, click.hostWindow === view.hostWindow, click.kind == .mouseUp else {
            _ = self.screen?.handle("lifted", [.string("ignored"), .null])
            return
        }
        let frame = view.rect(of: photo)
        let point = view.point(click.locationInWindow, fromHost: nil)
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
            self.subjectData = { subject.stickerData(outline: $0) }
            self.previews = previews
            _ = self.screen?.handle("lifted", [.string("ready"), previews.value])
        }))
    }

    private func prepare(cut: Bool, outlined: Bool) {
        recognition.set(nil)
        let request = UUID()
        export = request
        let photo = self.photo
        let subjectData = self.subjectData
        let preview = outlined ? previews?.outlined : previews?.plain
        Queue.concurrentDefaultQueue().async { [weak self] in
            let encoded: (data: Data, size: CGSize)?
            if cut {
                if let preview, let data = subjectData?(outlined) {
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

    private static func output(_ value: Value) -> (URL, CGSize)? {
        guard case let .record(fields) = value,
              let address = fields["url"]?.asString, let url = URL(string: address), url.isFileURL,
              let width = fields["width"]?.asDouble, let height = fields["height"]?.asDouble else { return nil }
        return (url, CGSize(width: width, height: height))
    }
}
