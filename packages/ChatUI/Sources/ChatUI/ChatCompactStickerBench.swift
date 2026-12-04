#if LOOM_BENCH
import Cocoa
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TGUIKit

enum ChatCompactStickerBench {
    private static let environment = ProcessInfo.processInfo.environment
    static let corpus = environment["SCREENLAB_STICKER_CORPUS"]
    private static let resourceNames = ["sticker_raster.webp", "sticker_lottie.tgs", "sticker_vp9.webm"]
    private static let resourceIds: [Int64] = [7_780_001, 7_780_002, 7_780_003]

    private static let effectId: Int64 = 42
    static let effects: AvailableMessageEffects? = {
        guard environment["SCREENLAB_STICKER_EFFECT"] == "1" else { return nil }
        let file = TelegramMediaFile.Accessor(Self.file(1))
        return AvailableMessageEffects(hash: 0, messageEffects: [
            .init(id: effectId, isPremium: false, emoticon: "🎉", staticIcon: nil, effectSticker: file, effectAnimation: file)
        ])
    }()

    static let textEffects: AvailableMessageEffects = {
        let file = TelegramMediaFile.Accessor(Self.file(1))
        return AvailableMessageEffects(hash: 0, messageEffects: [
            .init(id: effectId, isPremium: false, emoticon: "🎉", staticIcon: nil, effectSticker: file, effectAnimation: file),
            .init(id: 43, isPremium: false, emoticon: "🔥", staticIcon: nil, effectSticker: file, effectAnimation: nil)
        ])
    }()

    static let reactions = environment["SCREENLAB_STICKER_REACTIONS"] == "1"

    static func attributes(_ id: Int32) -> [MessageAttribute] {
        var result: [MessageAttribute] = effects == nil ? [] : [EffectMessageAttribute(id: effectId)]
        if reactions, let attribute = ChatBubbleCorpus.reactions(id, family: .reactions) {
            result.append(attribute)
        }
        if corpus == "live" {
            let ago: [Int32] = [600, 0, 0, 3 * 3600]
            result.append(EditedMessageAttribute(date: liveNow - ago[Int(id % 4)], isHidden: true))
        }
        return result
    }

    private static let liveNow = Int32(Date().timeIntervalSince1970)

    private static func liveMap(_ id: Int32) -> TelegramMediaMap {
        let map = ChatLoomDrawnVisualCorpus.map(1 + id % 48)
        let timeout: Int32
        switch id % 4 {
        case 1: timeout = 0x7fff_0000
        case 2: timeout = 900
        default: timeout = .max
        }
        return TelegramMediaMap(latitude: map.latitude, longitude: map.longitude, heading: nil, accuracyRadius: nil, venue: nil,
                                liveBroadcastingTimeout: timeout)
    }

    static func payload(_ id: Int32) -> (String, [Media])? {
        let kind = Int(id % 6)
        switch corpus {
        case "mixed", "group-mixed":
            if corpus == "group-mixed", (id - 1) % 120 < 96 { return nil }
            switch kind {
            case 0, 1, 2: return ("", [file(kind)])
            case 3: return ("", ChatBubbleCorpus.media(id, family: .dice))
            case 4: return (ChatBubbleCorpus.stickerText(id, family: .bigemoji) ?? "😀", [])
            default: return ("", [ChatLoomDrawnVisualCorpus.map(1 + id % 48)])
            }
        case "static": return ("", [file(0)])
        case "animated": return ("", [file(1)])
        case "video": return ("", [file(2)])
        case "dice": return ("", ChatBubbleCorpus.media(id, family: .dice))
        case "emoji": return (ChatBubbleCorpus.stickerText(id, family: .bigemoji) ?? "😀", [])
        case "map": return ("", [ChatLoomDrawnVisualCorpus.map(1 + id % 48)])
        case "live": return ("", [liveMap(id)])
        default: return nil
        }
    }

    private static func file(_ kind: Int) -> TelegramMediaFile {
        let size = PixelDimensions(width: 512, height: 512)
        var attributes: [TelegramMediaFileAttribute] = [.Sticker(displayText: "😀", packReference: nil, maskData: nil),
                                                        .ImageSize(size: size), .FileName(fileName: resourceNames[kind])]
        if kind == 2 {
            attributes.append(.Video(duration: 2, size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: "vp9"))
        }
        let id = resourceIds[kind]
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
                                 resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
                                 immediateThumbnailData: nil, mimeType: ["image/webp", "application/x-tgsticker", "video/webm"][kind],
                                 size: nil, attributes: attributes, alternativeRepresentations: [])
    }

    static func store(mediaBox: MediaBox) {
        guard corpus != nil else { return }
        ChatLoomDrawnVisualCorpus.store((1...Int32(corpus == "group-mixed" ? 120 : 48)).flatMap { payload($0)?.1 ?? [] }, mediaBox: mediaBox)
        if let repo = environment["SCREENLAB_REPO"] {
            let path = environment["SCREENLAB_STICKER_ASSETS"] ?? repo + "/submodules/telegram-ios/Telegram/WatchApp/Assets/SampleStickers"
            for (name, id) in zip(resourceNames, resourceIds) {
                if let data = try? Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent(name)) {
                    mediaBox.storeResourceData(LocalFileMediaResource(fileId: id).id, data: data, synchronous: true)
                }
            }
        }
    }
}
#endif
