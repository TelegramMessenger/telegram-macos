import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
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

    static func tileFields(_ item: ActionItem, index: Int, x: CGFloat, layout: PeerInfoLoomActionsLayout, fill: NSColor, names: inout [String: CGImage]) -> [String: Value] {
        let ink = item.text.isEmpty ? layout.ink : item.titleColor
        let inkHex = PeerInfoLoomRowsItem.hex(ink)
        let name = PeerInfoLoomActionImages.prefix + "tile:" + item.text + "|" + inkHex
        names[name] = item.image
        let iconSize = item.image.backingSize
        let textSize = item.titleSize
        return [
            "id": .string("\(index):\(item.animation.rawValue)"),
            "index": .int(index),
            "tile": .bool(true),
            "title": .string(item.text),
            "label": .string(item.text),
            "icon": .string(name),
            "x": .double(Double(x)),
            "w": .double(Double(layout.columnWidth)),
            "h": .double(Double(layout.height)),
            "iconX": .double(Double(round((layout.columnWidth - iconSize.width) / 2))),
            "iconY": .double(5),
            "iconW": .double(Double(iconSize.width)),
            "iconH": .double(Double(iconSize.height)),
            "textY": .double(Double(layout.height - textSize.height - 11)),
            "textW": .double(Double(textSize.width)),
            "textH": .double(Double(textSize.height)),
            "ink": .string(inkHex),
            "fill": .string(PeerInfoLoomRowsItem.hex(fill)),
        ]
    }

    static func menu(_ item: PeerInfoHeaderAction) -> [Value] {
        var menu: [Value] = []
        var separated = false
        for (subIndex, sub) in (item.subItems ?? []).enumerated() {
            if sub.destruct, !separated {
                separated = true
                menu.append(.record(["separator": .bool(true)]))
            }
            menu.append(.record([
                "id": .int(subIndex),
                "title": .string(sub.text),
                "icon": .string(sub.animation.rawValue),
                "destructive": .bool(sub.destruct),
            ]))
        }
        return menu
    }

    static func record(_ items: [PeerInfoHeaderAction], layout: PeerInfoLoomActionsLayout, images: PeerInfoLoomActionImages, titles: PeerInfoActionTitles, outset: CGFloat = 12) -> Value {
        let circle = PeerInfoLoomActionsLayout.profileCircleSize
        let ink = PeerInfoLoomRowsItem.hex(layout.ink)
        let tint = layout.tint.map(tint) ?? .string("")
        let tintAlpha = Double(layout.tint?.alphaComponent ?? 0)
        var names: [String: CGImage] = [:]
        var buttons: [Value] = []
        let ids = items.enumerated().map { "\($0.offset):\($0.element.animation.rawValue)" }
        titles.keep(layout.tileFill == nil ? Set(ids.map { "peerHeader:caption:" + $0 }) : [])
        let font = NSFont.normal(.text)
        var x: CGFloat = 0
        for (index, item) in items.enumerated() {
            if let fill = layout.tileFill, let topicItem = item.topicItem {
                var fields = tileFields(topicItem, index: index, x: x, layout: layout, fill: fill, names: &names)
                fields["menu"] = .list(menu(item))
                buttons.append(.record(LoomRecord(fields)))
                x += layout.columnWidth + layout.inset
                continue
            }
            let image = item.image.highlight(color: layout.ink)
            let name = PeerInfoLoomActionImages.prefix + item.text + "|" + ink
            names[name] = image
            let iconSize = image.backingSize
            let title = item.text.lowercased()
            let id = ids[index]
            let caption = titles.caption(id: "peerHeader:caption:" + id, text: title, width: layout.columnWidth, font: font, color: layout.ink)
            let size = caption.size
            let spans = caption.spans
            let fields: [String: Value] = [
                "id": .string(id),
                "index": .int(index),
                "tile": .bool(false),
                "title": .string(title),
                "titleSpans": spans,
                "label": .string(item.text),
                "icon": .string(name),
                "x": .double(Double(x)),
                "w": .double(Double(layout.columnWidth)),
                "h": .double(Double(layout.height)),
                "circleX": .double(Double(floor((layout.columnWidth - circle) / 2))),
                "iconX": .double(Double(round((circle - iconSize.width) / 2))),
                "iconY": .double(Double(floor((circle - iconSize.height) / 2))),
                "iconW": .double(Double(iconSize.width)),
                "iconH": .double(Double(iconSize.height)),
                "textX": .double(Double(CGFloat(roundf(Float((layout.columnWidth - size.width) / 2))))),
                "textY": .double(Double(floor(circle + 6 + (18 - size.height) / 2))),
                "textW": .double(Double(size.width)),
                "textH": .double(Double(size.height)),
                "ink": .string(ink),
                "tint": tint,
                "tintAlpha": .double(tintAlpha),
                "menu": .list(menu(item)),
            ]
            buttons.append(.record(LoomRecord(fields)))
            x += layout.columnWidth + layout.inset
        }
        images.set(names)
        let width = max(0, x - layout.inset)
        return .record(LoomRecord(["buttons": .list(buttons), "w": .double(Double(width)), "h": .double(Double(layout.height)), "outset": .double(Double(outset))]))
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
