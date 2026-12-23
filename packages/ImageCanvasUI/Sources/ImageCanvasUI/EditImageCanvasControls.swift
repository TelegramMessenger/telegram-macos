import Strings
import Foundation
import FoundationUtils
import ImageDecodeXPC
import InputDataUI
import LoomAppKit
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import LoomCore
import LoomUI

final class ImageCanvasHost: LoomBoundLibrary {
    let surface: LoomEmbeddedScreen
    var view: LoomView { surface.view }
    private let image: CGImage
    private var data: EditedImageData
    private var layers: [String: EditedImageData.Image] = [:]
    private var preview: CGImage
    private var generation = 0
    private var exportID: UUID?
    private var closed = false
    private let output = MetaDisposable(), clipboard = MetaDisposable()
    private weak var screen: LoomScreenController?
    private var context: (any AccountContextProtocol)?
    private var cutout = false
    private weak var window: Window?
    private let keyOwner = NSObject()
    private var copyHandler: (() -> Void)?
    private var pasteHandler: (() -> Bool)?
    private var edits: Atomic<(any Equatable)?>?
    private var confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?
    private var allowsAnimation = false

    convenience init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let environment = arguments.environment, let image: CGImage = arguments.native("image"), let url: URL = arguments.native("url") else { return nil }
        self.init(environment, account: context, image: image, data: arguments.native("data") ?? EditedImageData(originalUrl: url), crop: arguments.state)
        self.context = context
        (confirm, edits) = (arguments.native("confirm"), arguments.native("edits"))
        (allowsAnimation, cutout) = (arguments.state["allowsAnimation"] == .bool(true), arguments.state["canCutOut"] == .bool(true))
    }

    init?(_ environment: LoomUIEnvironment, account: (any AccountContextProtocol)?, image: CGImage, data: EditedImageData, crop: [String: Value] = [:]) {
        self.image = image
        self.preview = image
        self.data = data
        var assets: [String: EditedImageData.Image] = [:]
        func id(_ value: AnyHashable?) -> Value { .string(value.map { String(describing: $0) } ?? "") }
        func rect(_ r: CGRect) -> Value { ["x": .double(r.minX), "y": .double(r.minY), "w": .double(r.width), "h": .double(r.height)] }
        func items(_ values: [EditedImageData.Image]) -> Value {
            .list(values.map { item in
                let key = id(item.stableId).text
                assets[key] = item
                return ["id": .string(key), "image": .string("canvas:item:" + key), "mx": .double(item.multiplier.width), "my": .double(item.multiplier.height),
                        "x": .double(item.rect.minX), "y": .double(item.rect.minY), "w": .double(item.rect.width), "h": .double(item.rect.height)]
            })
        }
        func stack(_ actions: [EditedImageData.UndoRedoAction]) -> Value {
            .list(actions.map { action in
                switch action { case let .images(values, selected): return ["items": items(values), "selected": id(selected)] }
            })
        }
        let angle = data.angle
        var state: [String: Value] = ["sourceWidth": .int(image.width), "sourceHeight": .int(image.height),
            "undoStack": stack(data.undo), "redoStack": stack(data.redo), "items": items(data.images), "selectedItem": id(data.selectedImage),
            "saved": rect(data.selectedRect), "aspect": .string(data.dimensions), "mirrored": .bool(data.isHorizontalFlipped),
            "rotation": angle == 90 ? "right" : angle == -90 ? "left" : angle == 180 ? "down" : .null, "photo": "canvas:photo:0"]
        state["avatar"] = crop["avatar"]
        state["story"] = crop["story"]
        state["fixedSize"] = crop["fixedSize"]
        if let pixels = data.selectedPixelRect { state["savedCrop"] = rect(pixels) }
        layers = assets
        guard let surface = LoomEmbeddedScreen(.bundled(id: "avatar.editimage.crop", bundle: .module), environment: environment,
                                               account: account, frame: .zero, state: state, rendersInitially: false) else { return nil }
        self.surface = surface
        view.images = LoomClosureImageSource(prefix: "canvas:") { [weak self] key in
            key.hasPrefix("canvas:photo:") ? self?.preview : self?.layers[String(key.dropFirst("canvas:item:".count))]?.image
        }
        view.onFrameSizeChange = { [weak surface] _, size in _ = surface?.handle("canvasSize", [.double(size.width), .double(size.height)]) }
        render()
    }

    deinit { output.dispose(); clipboard.dispose() }

    private func render() {
        generation += 1
        let ticket = generation
        if data.angle == 0 && !data.isHorizontalFlipped && data.paintings.isEmpty && data.entities.isEmpty {
            preview = image
            view.runtime.set("photo", "canvas:photo:0")
            view.updateNow()
            return
        }
        ImageDecodeClient.synchronousQueue.async { [weak self, data, image] in
            let result = data.raster(image)
            DispatchQueue.main.async {
                guard let self, ticket == self.generation, !self.closed else { return }
                guard let result else { self.fail(); return }
                self.preview = result
                self.view.runtime.set("photo", .string("canvas:photo:\(ticket)"))
                self.view.updateNow()
            }
        }
    }

    private func read(_ fields: LoomRecord) -> (CGRect, CGSize)? {
        func rect(_ value: Value?) -> CGRect? {
            guard case let .record(r) = value, let x = r["x"]?.asFiniteDouble, let y = r["y"]?.asFiniteDouble,
                  let w = r["w"]?.asFiniteDouble, let h = r["h"]?.asFiniteDouble, w > 0, h > 0 else { return nil }
            return CGRect(x: x, y: y, width: w, height: h)
        }
        func selection(_ value: LoomRecord) -> ([EditedImageData.Image], AnyHashable?) {
            let items = (value["items"]?.asList ?? []).compactMap { item -> EditedImageData.Image? in
                guard case let .record(row) = item, var layer = layers[row["id"]?.text ?? ""], let frame = rect(item),
                      let mx = row["mx"]?.asFiniteDouble, let my = row["my"]?.asFiniteDouble else { return nil }
                layer.rect = frame
                layer.multiplier = CGSize(width: mx, height: my)
                return layer
            }
            return (items, layers[value["selected"]?.text ?? ""]?.stableId)
        }
        func stack(_ name: String) -> [EditedImageData.UndoRedoAction] {
            (fields[name]?.asList ?? []).compactMap { value in
                guard case let .record(row) = value else { return nil }
                let (images, selected) = selection(row)
                return .images(images, selected)
            }
        }
        guard let frame = rect(fields["rect"]),
              let width = fields["width"]?.asFiniteDouble, let height = fields["height"]?.asFiniteDouble else { return nil }
        data.selectedRect = frame
        data.orientation = ["right": .right, "down": .down, "left": .left][fields["orientation"]?.text ?? ""]
        data.dimensions = fields["dimensions"]?.text ?? "none"
        data.isHorizontalFlipped = fields["isHorizontalFlipped"]?.isTruthy == true
        (data.images, data.selectedImage) = selection(fields)
        data.undo = stack("undo")
        data.redo = stack("redo")
        return (rect(fields["crop"]) ?? frame, CGSize(width: width, height: height))
    }

    private func status(_ value: Value) { screen?.handle("canvasStatus", [value]) }
    private func fail() { screen?.handle("saveResult", ["saveFailed"]) }

    private func paintChanged() {
        status(["paintingCount": .int(data.paintings.count), "entityCount": .int(data.entities.count)])
        render()
    }

    private func present(_ operation: String, crop: CGRect) {
        guard let context else { return }
        let window = screen?.hostModal?.window ?? context.window, analytics = screen?.analyticsContext
        status(["elementsHidden": true])
        let restore: () -> Void = { [weak self] in self?.status(["elementsHidden": false]) }
        ImageDecodeClient.synchronousQueue.async { [weak self, data, image] in
            let bitmap = operation == "openDraw" ? data.raster(image, paint: false) : data.raster(image, crop: crop)
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                guard let bitmap else { restore(); self.fail(); return }
                let editor: ModalPresentable?
                if operation == "openDraw" {
                    editor = makeImageCanvas(bitmap, context: context, actions: data.paintings.map { $0.transform(data, restore: true) }, entities: data.entities.map { $0.transform(data, restore: true) },
                        options: EditImageCanvasOptions(analyticsContext: analytics), closed: restore) { [weak self] strokes, entities in
                        self?.data.paintings = strokes.map { $0.transform(data) }
                        self?.data.entities = entities.map { $0.transform(data) }
                        self?.paintChanged()
                    } as? ModalPresentable
                } else if #available(macOS 14, *) {
                    let cutout = ImageCutout(bitmap, window: window) { [weak self] url, _ in self?.screen?.handle("cutoutApplied", [.string(url.absoluteString)]) }
                    editor = LoomScreens.modal("imagecanvas.cutout", context: context, native: ["cutout": cutout, "analyticsContext": analytics as Any], onClose: restore)
                } else { editor = nil }
                guard let editor else { restore(); return }
                LoomScreens.present(editor, for: window, style: .fade.animated(false))
            }
        }
    }

    private func export(_ rect: CGRect, _ size: CGSize) {
        let id = UUID()
        exportID = id
        status(["isExporting": true])
        let revision = view.runtime.value(of: "revision")
        let ticket = generation
        let signal = EditedImageData.generateNewUrl(data: data, selectedRect: rect, selectedImageSize: size, allowsAnimation: allowsAnimation)
        output.set((signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, !self.closed, self.exportID == id else { return }
            self.status(["isExporting": false])
            guard case let .success(url) = result, self.view.runtime.value(of: "revision") == revision, self.generation == ticket else { self.fail(); return }
            let commit = { [weak self] in
                guard let self, !self.closed, self.exportID == id else { return }
                self.exportID = nil
                guard self.view.runtime.value(of: "revision") == revision, self.generation == ticket else {
                    self.screen?.handle("saveResult", ["editsChanged"])
                    return
                }
                self.data.selectedPixelRect = rect
                _ = self.edits?.swap(url == self.data.originalUrl ? nil : self.data)
                self.screen?.handle("saveResult", [.string(url.absoluteString)])
            }
            if let confirm = self.confirm { confirm(.single(url), commit) } else { commit() }
        }))
    }

    private func paste() {
        let request = AppAction<PlatformPasteboard, Signal<[URL], NoError>>("avatarEditor.pasteboardUrls")
        guard let context, let urls = AppActions.perform(request, context, Platform.current.pasteboard) else { return }
        clipboard.set((urls |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> map { urls in
            urls.compactMap { url in isolatedEditorImage(contentsOf: url).map { (url, $0) } }
        } |> deliverOnMainQueue).start(next: { [weak self] decoded in
            guard let self, !self.closed else { return }
            let items = decoded.map { url, image -> Value in
                let id = arc4random64(), key = String(id)
                self.layers[key] = .init(url: url, image: image, stableId: id, rect: .zero, multiplier: .zero, rotation: 0)
                return ["id": .string(key), "image": .string("canvas:item:" + key), "width": .int(image.width), "height": .int(image.height),
                        "tx": .double(.random(in: 0..<1)), "ty": .double(.random(in: 0..<1))]
            }
            self.surface.handle("insertImages", [.list(items)])
        }))
    }

    private func attach(_ next: Window?) {
        guard next !== window else { return }
        window?.removeAllHandlers(for: keyOwner)
        window?.copyhandler = copyHandler
        window?.pastehandler = pasteHandler
        window = next
        guard let next else { return }
        let take: (String, Bool) -> Bool = { [weak self] name, shift in self?.screen?.loomView?.handleTaking("windowShortcut", [.string(name), .bool(shift)]) == true }
        let bindings: [(KeyboardKey, String, PlatformModifierFlags?)] = [(.R, "rotate", .command), (.D, "draw", .command), (.Delete, "delete", nil), (.Z, "undo", .command), (.Z, "redo", [.command, .shift])]
        for (key, name, flags) in bindings {
            next.set(handler: { take(name, $0.modifiers.contains(.shift)) ? .invoked : .rejected }, with: keyOwner, for: key, priority: .modal, modifierFlags: flags)
        }
        copyHandler = next.copyhandler
        pasteHandler = next.pastehandler
        next.copyhandler = { [copyHandler] in if !take("copy", false) { copyHandler?() } }
        next.pastehandler = { [pasteHandler] in take("paste", false) || (pasteHandler?() ?? false) }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let available: Bool
        if #available(macOS 14, *) { available = true } else { available = false }
        screen.state["data"] = ["ready": true, "canCutOut": .bool(cutout), "cutoutAvailable": .bool(available), "doneString": screen.state["doneString"] ?? .null,
            "elementsHidden": false, "isExporting": false, "paintingCount": .int(data.paintings.count), "entityCount": .int(data.entities.count), "dimensions": .string(data.dimensions)]
        let libraries = LoomLibraries([LoomTelegramLibraries.imageCanvas])
        libraries.bindAction("imageCanvas.perform") { [weak self] (command: Value, _: LoomCall) in
            guard let self, !self.closed else { return }
            switch command {
            case "cancel": self.exportID = nil
            case "paste": self.paste()
            default: self.surface.handle("canvasCommand", [command])
            }
        }
        screen.libraries = libraries
        screen.media = { [weak self] element, _ in
            guard let self, element.style.image == "editImage.canvas" else { return nil }
            return LoomHostedControl(self.view) { [weak self] element in self?.view.runtime.set("hidden", .bool(element.style.hidden)); self?.view.updateNow() }
        }
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.hostModal?.onAppear = { [weak self] in self?.attach($0.window) }
        surface.onEvent = { [weak self] event, args in
            guard let self, !self.closed else { return }
            if event == "backdrop" { self.screen?.handle("backdropCancel") }
            if event == "statusChanged", let value = args.first { self.status(value) }
            guard event == "canvasOutput", args.count == 2, case let .record(edit) = args[1], let (crop, size) = self.read(edit) else { return }
            switch args[0] {
            case "copy":
                if let layer = self.data.images.first(where: { $0.stableId == self.data.selectedImage }) { Platform.current.pasteboard.write(fileURLs: [layer.url], images: [PlatformImage(layer.image)]) }
            case "save": self.export(crop, size)
            case "openDraw": self.present("openDraw", crop: crop)
            case "openCutout" where self.cutout: self.present("openCutout", crop: crop)
            case "reset": self.data.paintings = []; self.data.entities = []; self.paintChanged()
            case "rotate", "flip": self.render()
            default: break
            }
        }
        view.onWindowChange = { [weak self] change in if case let .attachment(window) = change { self?.attach(window as? Window) } }
    }

    func close() {
        guard !closed else { return }
        closed = true
        output.dispose()
        clipboard.dispose()
        attach(nil as Window?)
    }
}
