import CLoomHost
import Foundation
import ImageDecodeIsolated
import LoomCore

final class ClientPhotoEditor {
    private static let canvas = "editImage.canvas", photo = "canvas:photo:0"

    private(set) var screen: Screen?
    private var crop: Screen?
    private let picture: DecodedImage
    private let images: ImageDecodeIsolatedClient
    private let done: (EncodedPhoto?) -> Void
    private let preview = ClientImage()
    private var made: EncodedPhoto?
    private var previews = 0
    private var saves = 0

    init?(_ picture: DecodedImage, images: ImageDecodeIsolatedClient, on pages: ClientPages, _ done: @escaping (EncodedPhoto?) -> Void) {
        (self.picture, self.images, self.done) = (picture, images, done)
        let clear = "#00000000", source: [String: Value] = ["sourceWidth": .int(picture.width), "sourceHeight": .int(picture.height), "avatar": true, "photo": .string(Self.photo)]
        let facts: Value = ["ready": true, "elementsHidden": false, "isExporting": false, "canCutOut": false, "cutoutAvailable": false, "doneString": .null, "paintingCount": 0, "entityCount": 0, "dimensions": "none"]
        crop = pages.make("avatar.editimage.crop", source, background: clear)
        screen = pages.make("avatar.editimage", ["data": facts], background: clear) { [weak self] in self?.connect($0) }
        guard let screen, let crop else { return nil }
        preview.show(picture.width, picture.height, picture.pixels)
        screen.embedded = { [weak crop] in $0 == Self.canvas ? crop : nil }
        crop.resized = { [weak crop] in _ = crop?.send("canvasSize", [.double(Double($0.width)), .double(Double($0.height))]) }
        crop.emitted = { [weak self, weak pages] name, values in
            guard name == "canvasOutput", values.first == "openDraw" else { return self?.handle(name, values) == true }
            pages?.unavailable()
            return true
        }
        crop.draw { [weak self] name, canvas, rect in
            guard let self, name == Self.photo else { return false }
            self.preview.draw(canvas, rect)
            return true
        }
    }

    private func connect(_ libraries: LoomLibraries) {
        libraries.implementAction("imageCanvas.perform") { [weak self] arguments, _ in
            if arguments.first == "cancel" { self?.saves += 1 } else { _ = self?.crop?.send("canvasCommand", arguments) }
        }
        libraries.implementAction("ui.done") { [weak self] arguments, _ in self?.done(arguments.first?.asString?.hasPrefix("file:") == true ? self?.made : nil) }
    }

    private func handle(_ name: String, _ values: [Value]) -> Bool {
        switch name {
        case "backdrop": return screen?.send("backdropCancel") == true
        case "statusChanged": return screen?.send("canvasStatus", values) == true
        case "canvasOutput":
            guard values.count == 2, let edit = values[1].fields else { return false }
            if values[0] == "save" { save(edit) } else { show(edit) }
            return true
        default: return false
        }
    }

    private func show(_ edit: [String: Value]) {
        previews += 1
        let place = previews
        DispatchQueue.global(qos: .userInitiated).async { [weak self, picture] in
            guard let turned = picture.turned(edit) else { return }
            DispatchQueue.main.async {
                guard let self, self.previews == place else { return }
                self.preview.show(turned.width, turned.height, turned.pixels)
                loom_host_redraw()
            }
        }
    }

    private func save(_ edit: [String: Value]) {
        saves += 1
        let place = saves
        screen?.send("canvasStatus", [["isExporting": true]])
        DispatchQueue.global(qos: .userInitiated).async { [weak self, picture, images] in
            images.photo(picture.turned(edit, cropped: true)?.png() ?? Data()) { result in
                DispatchQueue.main.async {
                    guard let self, self.saves == place else { return }
                    self.screen?.send("canvasStatus", [["isExporting": false]])
                    guard case let .success(photo) = result, self.crop?.value("revision") == edit["revision"] else { return _ = self.screen?.send("saveResult", ["saveFailed"]) }
                    self.made = photo
                    self.screen?.send("saveResult", ["file:"])
                }
            }
        }
    }
}

extension DecodedImage {
    func turned(_ edit: [String: Value], cropped: Bool = false) -> DecodedImage? {
        let crop = cropped ? edit["crop"]?.fields : nil
        func number(_ name: String, _ whole: Int) -> Int? { cropped ? crop?[name]?.asDouble.flatMap { Int(exactly: $0) } : whole }
        let orientation = edit["orientation"]?.asString, isMirrored = edit["isHorizontalFlipped"]?.isTruthy == true
        let full = orientation == "left" || orientation == "right" ? (width: height, height: width) : (width: width, height: height)
        guard let x = number("x", 0), let y = number("y", 0), let columns = number("w", full.width), let rows = number("h", full.height),
              (1 ... full.width).contains(columns), (1 ... full.height).contains(rows), (0 ... full.width - columns).contains(x), (0 ... full.height - rows).contains(y) else { return nil }
        func place(_ x: Int, _ y: Int) -> Int {
            let x = isMirrored ? full.width - 1 - x : x
            switch orientation {
            case "right": return (x * width + width - 1 - y) * 4
            case "down": return ((height - 1 - y) * width + width - 1 - x) * 4
            case "left": return ((height - 1 - x) * width + y) * 4
            default: return (y * width + x) * 4
            }
        }
        let start = place(x, y), across = place(x + 1, y) - start, down = place(x, y + 1) - start
        var part = [UInt8](), source = 0
        part.reserveCapacity(columns * rows * 4)
        for row in 0 ..< rows {
            source = start + row * down
            for _ in 0 ..< columns {
                part.append(pixels[source])
                part.append(pixels[source + 1])
                part.append(pixels[source + 2])
                part.append(pixels[source + 3])
                source += across
            }
        }
        return DecodedImage(width: columns, height: rows, pixels: part)
    }
}
