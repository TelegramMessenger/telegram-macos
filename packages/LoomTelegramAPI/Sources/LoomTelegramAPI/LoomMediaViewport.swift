import LoomCore

public enum LoomMediaCommand {
    case visibility(String), scroll(String, String, Value, String), top, restore(Value?, Double)
    case send(String, String, Bool, Bool), premium(String), openSet(String), openMediaSet(String)
    case favoriteLimit, createSticker, drag(String, Bool), pin(String), peek

    public static func decode(_ name: String, _ args: [Value]) -> Self? {
        var decoder = AppDataDecoder(args)
        func key(_ value: Value) -> String? {
            guard let key = value.asString, key.utf8.count <= 1024 else { return nil }
            return key
        }
        switch name {
        case "stickerPanel.mediaVisibility": return args.count == 1 ? key(decoder.value()).map(Self.visibility) : nil
        case "stickerPanel.scrollMedia":
            guard args.count == 4, let header = key(decoder.value()), let section = key(decoder.value()), let event = args.last.flatMap(key), !event.isEmpty else { return nil }
            return .scroll(header, section, decoder.value(), event)
        case "stickerPanel.mediaToTop": return args.isEmpty ? .top : nil
        case "stickerPanel.restoreMedia":
            guard args.count == 1 else { return nil }
            let state = decoder.value()
            if state == .null { return .restore(nil, 0) }
            guard case let .record(fields) = state, let key = fields["key"], let offset = fields["offset"]?.asFiniteDouble else { return nil }
            return .restore(key, offset)
        case "stickerPanel.sendSticker":
            guard args.count == 4, let media = key(decoder.value()), let pack = key(decoder.value()), case let .bool(silent) = decoder.value(), case let .bool(scheduled) = decoder.value() else { return nil }
            return .send(media, pack, silent, scheduled)
        case "stickerPanel.previewPremiumSticker": return args.count == 1 ? key(decoder.value()).map(Self.premium) : nil
        case "stickerPanel.openStickerSet": return args.count == 1 ? key(decoder.value()).map(Self.openSet) : nil
        case "stickerPanel.openMediaSet": return args.count == 1 ? key(decoder.value()).map(Self.openMediaSet) : nil
        case "stickerPanel.favoriteLimit": return args.isEmpty ? .favoriteLimit : nil
        case "stickerPanel.createSticker": return args.isEmpty ? .createSticker : nil
        case "stickerPanel.pinMedia": return args.count == 1 ? key(decoder.value()).map(Self.pin) : nil
        case "stickerPanel.dragMedia":
            guard args.count == 2, let id = key(decoder.value()), case let .bool(ended) = decoder.value() else { return nil }
            return .drag(id, ended)
        case "ui.peekMedia": return args.isEmpty ? .peek : nil
        default: return nil
        }
    }

    public static let actions = ["stickerPanel.mediaVisibility", "stickerPanel.scrollMedia", "stickerPanel.mediaToTop", "stickerPanel.restoreMedia", "stickerPanel.sendSticker",
        "stickerPanel.previewPremiumSticker", "stickerPanel.openStickerSet", "stickerPanel.openMediaSet", "stickerPanel.favoriteLimit", "stickerPanel.createSticker", "stickerPanel.dragMedia", "stickerPanel.pinMedia", "ui.peekMedia"]
}
