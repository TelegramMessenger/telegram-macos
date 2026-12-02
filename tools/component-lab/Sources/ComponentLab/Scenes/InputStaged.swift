import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum InputStagedScene: LabScene {
    static let name = "inputstaged"
    static let summary = "The staged files row above the input: a copy of ChatUI ChatInputStagedFilesView (TileView controls in a HorizontalScrollView) against chat.input.staged.loom (S-404)"

    static let width: CGFloat = 560
    static let height: CGFloat = 80
    static let tile: CGFloat = 64
    static let wideTile: CGFloat = 200
    static let icon: CGFloat = 40

    struct File {
        let id: Int
        let image: Bool
        let name: String
        let info: String
        let tint: (CGFloat, CGFloat, CGFloat)
    }

    static let mixed = [
        File(id: 1, image: true, name: "IMG_0001.png", info: "", tint: (0.9, 0.3, 0.2)),
        File(id: 11, image: false, name: "Location", info: "52.37403, 4.88969", tint: (0, 0, 0)),
        File(id: 2, image: true, name: "IMG_0002.png", info: "", tint: (0.2, 0.6, 0.3)),
        File(id: 12, image: false, name: "A shopping list with a long name for the middle truncation", info: "2 items", tint: (0, 0, 0)),
        File(id: 3, image: true, name: "IMG_0003.png", info: "", tint: (0.2, 0.3, 0.9)),
    ]

    static var stagedFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/Loom/chat.input.staged.loom")
    }

    static let split: (decls: String, body: String) = {
        let source = (try? String(contentsOf: stagedFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nScrollView(") else { return ("", "") }
        let decls = source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") || $0.hasPrefix("meta background") }.joined(separator: "\n")
        return (decls, String(source[source.index(after: range.lowerBound)...]))
    }()

    static var thumbs: [Int: CGImage] = [:]

    static func thumbnail(_ file: File) -> CGImage? {
        if let image = thumbs[file.id] { return image }
        let image: CGImage?
        if file.image {
            let w = 192, h = 144
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(srgbRed: file.tint.0, green: file.tint.1, blue: file.tint.2, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.8))
            ctx.fillEllipse(in: CGRect(x: w / 4, y: h / 4, width: w / 2, height: h / 2))
            image = ctx.makeImage()
        } else {
            image = symbol(file.id == 11 ? "mappin.and.ellipse" : "checklist", color: NSColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1), size: 22, weight: .medium)
        }
        thumbs[file.id] = image
        return image
    }

    static func symbol(_ name: String, color: NSColor, size: CGFloat, weight: NSFont.Weight) -> CGImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight)) else { return nil }
        return image.precomposed(color)
    }

    static let remove = symbol("xmark", color: .white, size: 9, weight: .bold)

    static func crop(_ image: CGImage, aspect size: CGSize) -> CGImage? {
        guard size.width > 0, size.height > 0, image.width > 0, image.height > 0 else { return image }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let k = max(size.width / w, size.height / h)
        let cw = min(w, (size.width / k).rounded()), ch = min(h, (size.height / k).rounded())
        guard cw < w || ch < h else { return image }
        return image.cropping(to: CGRect(x: ((w - cw) / 2).rounded(.down), y: ((h - ch) / 2).rounded(.down), width: cw, height: ch)) ?? image
    }

    final class Tile: Control {
        let preview = View()
        let nameView = TextView()
        let infoView = TextView()
        let removeButton = ImageButton()
        var file: File?

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            scaleOnClick = true
            layer?.cornerRadius = 12
            preview.layer?.cornerRadius = 12
            preview.layer?.masksToBounds = true
            preview.layer?.contentsGravity = .resizeAspectFill
            preview.isEventLess = true
            nameView.userInteractionEnabled = false
            nameView.isSelectable = false
            infoView.userInteractionEnabled = false
            infoView.isSelectable = false
            removeButton.autohighlight = false
            removeButton.scaleOnClick = true
            removeButton.layer?.cornerRadius = 10
            addSubview(preview)
            addSubview(nameView)
            addSubview(infoView)
            addSubview(removeButton)
            contextMenu = { ContextMenu() }
        }

        required init?(coder: NSCoder) {
            fatalError()
        }

        func update(_ file: File, palette: ColorPalette) {
            let reload = self.file?.id != file.id
            self.file = file
            toolTip = file.name
            backgroundColor = palette.grayText.withAlphaComponent(0.12)
            removeButton.backgroundColor = NSColor.black.withAlphaComponent(0.55)
            if let remove = InputStagedScene.remove {
                removeButton.set(image: remove, for: .Normal)
            }
            removeButton.setFrameSize(NSMakeSize(20, 20))
            if file.image {
                nameView.isHidden = true
                infoView.isHidden = true
                preview.layer?.contentsGravity = .resizeAspectFill
            } else {
                nameView.isHidden = false
                infoView.isHidden = false
                preview.layer?.contentsGravity = .resizeAspect
                let textWidth = InputStagedScene.wideTile - 12 - InputStagedScene.icon - 10 - 26
                let name = TextViewLayout(.initialize(string: file.name, color: palette.text, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .middle)
                name.measure(width: textWidth)
                nameView.update(name)
                let info = TextViewLayout(.initialize(string: file.info, color: palette.grayText, font: .normal(.small)), maximumNumberOfLines: 1, truncationType: .end)
                info.measure(width: textWidth + 20)
                infoView.update(info)
            }
            if reload {
                preview.layer?.contents = InputStagedScene.thumbnail(file)
            }
            needsLayout = true
        }

        override func layout() {
            super.layout()
            if nameView.isHidden {
                preview.frame = bounds
            } else {
                let icon = InputStagedScene.icon
                preview.frame = NSMakeRect(12, floor((frame.height - icon) / 2), icon, icon)
                let x = preview.frame.maxX + 10
                let textHeight = nameView.frame.height + 2 + infoView.frame.height
                let y = floor((frame.height - textHeight) / 2)
                nameView.setFrameOrigin(NSMakePoint(x, y))
                infoView.setFrameOrigin(NSMakePoint(x, y + nameView.frame.height + 2))
            }
            removeButton.setFrameOrigin(NSMakePoint(frame.width - removeButton.frame.width - 4, 4))
        }
    }

    final class Legacy: View {
        let scrollView = HorizontalScrollView()
        let documentView = View()
        var tiles: [Tile] = []
        var palette: ColorPalette?

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            scrollView.drawsBackground = false
            scrollView.background = .clear
            scrollView.hasHorizontalScroller = false
            scrollView.documentView = documentView
            scrollView.frame = bounds
            addSubview(scrollView)
        }

        required init?(coder: NSCoder) {
            fatalError()
        }

        override var isFlipped: Bool { true }

        func apply(_ files: [File]) {
            guard let palette else { return }
            let reused = Dictionary(tiles.compactMap { tile in tile.file.map { ($0.id, tile) } }, uniquingKeysWith: { first, _ in first })
            var next: [Tile] = []
            for file in files {
                let tile = reused[file.id] ?? {
                    let tile = Tile(frame: NSMakeRect(0, 0, file.image ? InputStagedScene.tile : InputStagedScene.wideTile, InputStagedScene.tile))
                    documentView.addSubview(tile)
                    return tile
                }()
                tile.update(file, palette: palette)
                next.append(tile)
            }
            let kept = Set(next.map { ObjectIdentifier($0) })
            for tile in tiles where !kept.contains(ObjectIdentifier(tile)) {
                tile.removeFromSuperview()
            }
            tiles = next
            let widths = tiles.map { $0.file?.image == false ? InputStagedScene.wideTile : InputStagedScene.tile }
            let total = 10 * 2 + widths.reduce(0, +) + CGFloat(max(0, tiles.count - 1)) * 8
            documentView.setFrameSize(NSMakeSize(max(total, scrollView.frame.width), InputStagedScene.height))
            let y = floor((InputStagedScene.height - InputStagedScene.tile) / 2) + 2
            var x: CGFloat = 10
            for (index, view) in tiles.enumerated() {
                view.frame = NSMakeRect(x, y, widths[index], InputStagedScene.tile)
                x += widths[index] + 8
            }
        }
    }

    final class Images: LoomImageSource {
        func handles(_ name: String) -> Bool { name.hasPrefix("chatStaged:") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name == "chatStaged:remove" {
                update(InputStagedScene.remove, false)
                return nil
            }
            let parts = name.split(separator: ":")
            guard parts.count >= 3, let id = Int(parts[2]), let file = (mixed.first { $0.id == id }) else {
                update(nil, false)
                return nil
            }
            update(InputStagedScene.thumbnail(file).flatMap { file.image ? InputStagedScene.crop($0, aspect: size) : $0 }, false)
            return nil
        }
    }

    static func hex(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.deviceRGB) else { return "text" }
        func byte(_ value: CGFloat) -> Int { Int((max(0, min(1, value)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x%02x", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent), byte(rgb.alphaComponent))
    }

    static func state(_ files: [File], _ palette: ColorPalette) -> [String: Value] {
        let textWidth = wideTile - 12 - icon - 10 - 26
        let records: [Value] = files.map { file in
            var fields: [String: Value] = [
                "id": .int(file.id),
                "image": .bool(file.image),
                "w": .double(Double(file.image ? tile : wideTile)),
                "thumb": .string("chatStaged:\(file.image ? "thumb" : "icon"):\(file.id):0"),
                "name": .string(file.name),
            ]
            if !file.image {
                let name = TextViewLayout(.initialize(string: file.name, color: palette.text, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .middle)
                name.measure(width: textWidth)
                let info = TextViewLayout(.initialize(string: file.info, color: palette.grayText, font: .normal(.small)), maximumNumberOfLines: 1, truncationType: .end)
                info.measure(width: textWidth + 20)
                let y = floor((tile - (name.layoutSize.height + 2 + info.layoutSize.height)) / 2)
                fields["info"] = .string(file.info)
                fields["infoColor"] = .string(hex(palette.grayText))
                fields["nameY"] = .double(Double(y))
                fields["infoY"] = .double(Double(y + name.layoutSize.height + 2))
            }
            return .record(LoomRecord(fields))
        }
        let removeSize = remove?.systemSize ?? .zero
        return ["s": .record(LoomRecord([
            "files": .list(records),
            "bg": .string(hex(palette.grayText.withAlphaComponent(0.12))),
            "remove": .string(remove == nil ? "" : "chatStaged:remove"),
            "removeW": .double(Double(removeSize.width)),
            "removeH": .double(Double(removeSize.height)),
            "removeLabel": .string("Remove"),
            "reveal": .string(""),
        ]))]
    }

    static func variant(_ name: String, _ files: [File], update: [File]) -> LabVariant {
        let palette = whitePalette
        var v = LabVariant(name: name, size: NSSize(width: width, height: height), legacy: { env in
            let view = Legacy(frame: NSRect(x: 0, y: 0, width: width, height: height))
            view.backgroundColor = env.palette.listBackground
            view.palette = env.palette
            view.apply(files)
            return view
        }, loom: split.body, decls: split.decls, state: state(files, palette))
        v.perfLegacyUpdate = { ($0 as? Legacy)?.apply(update) }
        v.perfLegacyRevert = { ($0 as? Legacy)?.apply(files) }
        v.perfLoomUpdate = state(update, palette)
        v.loomImages = Images()
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("mixed", mixed, update: Array(mixed.dropFirst())),
            variant("images", mixed.filter { $0.image }, update: mixed.filter { $0.image }.dropLast() + []),
            variant("files", mixed.filter { !$0.image }, update: Array(mixed.filter { !$0.image }.reversed())),
        ]
    }
}
