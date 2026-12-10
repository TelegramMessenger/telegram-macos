import Cocoa
import TGUIKit
import LoomCore
import LoomTelegram
import LoomUI


final class PeerInfoActionTitles {
    struct Caption {
        let size: NSSize
        let spans: Value
    }

    private struct Key: Equatable {
        let text: String
        let width: CGFloat
        let font: NSFont
        let color: NSColor
    }

    private var entries: [String: (Key, Caption)] = [:]
    let registry: LoomHostText

    init(registry: LoomHostText = LoomHostText(limit: 5, keepsTextForRegistration: true)) {
        self.registry = registry
    }

    func keep(_ ids: Set<String>) {
        for id in entries.keys.filter({ !ids.contains($0) }) {
            entries.removeValue(forKey: id)
            registry.unregister(id)
        }
    }

    func caption(id: String, text: String, width: CGFloat, font: NSFont, color: NSColor) -> Caption {
        let key = Key(text: text, width: width, font: font, color: color)
        if let cached = entries[id], cached.0 == key {
            return cached.1
        }
        let attributed = NSAttributedString.initialize(string: text, color: color, font: font)
        let caption: Caption
        if let layout = TextSystem.shapeAttributedText(attributed, maxWidth: width, alignment: .center, lineLimit: 1) {
            let generation = registry.register(id, layout.withFixedColors())
            caption = Caption(size: layout.size, spans: LoomHostText.spans(id: id, generation: generation, text: text))
        } else {
            registry.unregister(id)
            caption = Caption(size: .zero, spans: .null)
        }
        entries[id] = (key, caption)
        return caption
    }
}

enum PeerInfoLoomActionsRecord {
    static func tint(_ color: NSColor) -> Value {
        let c = color.usingColorSpace(.sRGB) ?? color
        return .list([.double(Double(c.redComponent)), .double(Double(c.greenComponent)), .double(Double(c.blueComponent))])
    }

    static func record(_ items: [PeerInfoHeaderAction], layout: PeerInfoLoomActionsLayout, images: PeerInfoLoomActionImages, titles: PeerInfoActionTitles) -> Value {
        let ink = PeerInfoLoomRowsItem.hex(layout.ink)
        let captionIDs = items.enumerated().map { "peerHeader:caption:\($0.offset):\($0.element.animation.rawValue)" }
        titles.keep(layout.tileFill == nil ? Set(captionIDs) : [])
        let font = NSFont.normal(.text)
        var names: [String: CGImage] = [:]
        let buttons = items.enumerated().map { index, item -> Value in
            let image: CGImage
            let imageName: String
            let textSize: CGSize
            let spans: Value
            let captionX: Value
            let topicInk: Value
            if layout.tileFill != nil, let topic = item.topicItem {
                image = topic.image
                let titleInk = PeerInfoLoomRowsItem.hex(topic.titleColor)
                topicInk = .string(titleInk)
                imageName = PeerInfoLoomActionImages.prefix + "tile:" + topic.text + "|" + (topic.text.isEmpty ? ink : titleInk)
                textSize = topic.titleSize
                spans = .null
                captionX = .null
            } else {
                image = item.image.highlight(color: layout.ink)
                imageName = PeerInfoLoomActionImages.prefix + item.text + "|" + ink
                let caption = titles.caption(id: captionIDs[index], text: item.text.lowercased(), width: layout.columnWidth, font: font, color: layout.ink)
                textSize = caption.size
                spans = caption.spans
                captionX = .double(Double(roundf(Float((layout.columnWidth - textSize.width) / 2))))
                topicInk = .null
            }
            names[imageName] = image
            let iconSize = image.backingSize
            let subItems = (item.subItems ?? []).map { sub in
                Value.record([
                    "text": .string(sub.text),
                    "animation": .string(sub.animation.rawValue),
                    "destruct": .bool(sub.destruct),
                ])
            }
            return .record([
                "animation": .string(item.animation.rawValue),
                "label": .string(item.text),
                "icon": .string(imageName),
                "iconW": .double(Double(iconSize.width)),
                "iconH": .double(Double(iconSize.height)),
                "textW": .double(Double(textSize.width)),
                "textH": .double(Double(textSize.height)),
                "titleSpans": spans,
                "captionX": captionX,
                "topicInk": topicInk,
                "subItems": .list(subItems),
            ])
        }
        images.set(names)
        return .record([
            "buttons": .list(buttons),
            "columnWidth": .double(Double(layout.columnWidth)),
            "inset": .double(Double(layout.inset)),
            "h": .double(Double(layout.height)),
            "ink": .string(ink),
            "tint": layout.tint.map(tint) ?? .null,
            "tintAlpha": layout.tint.map { .double(Double($0.alphaComponent)) } ?? .null,
            "tileFill": layout.tileFill.map { .string(PeerInfoLoomRowsItem.hex($0)) } ?? .null,
        ])
    }
}

final class PeerInfoLoomActionImages: LoomImageSource {
    static let prefix = "peerActions:"
    private var images: [String: CGImage] = [:]

    func set(_ images: [String: CGImage]) {
        self.images = images
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func contains(_ name: String) -> Bool {
        images[name] != nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}
