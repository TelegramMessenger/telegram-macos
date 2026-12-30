import Foundation
import ChatCore
import TelegramCore
import PlatformServices
import TelegramContext
import TelegramTheme
import Strings
import InputDataUI
import LoomCore
import LoomUI
import TelegramUtils

extension ChatInputPartScreen {
    private static func actionKind(_ action: ReplyMarkupButtonAction) -> (String, Bool) {
        switch action {
        case let .url(url): return ("url", url.isSingleEmoji)
        case .payment: return ("payment", false)
        case .switchInline: return ("switchInline", false)
        case .openUserProfile: return ("openUserProfile", false)
        case .openWebApp: return ("openWebApp", false)
        case .openWebView: return ("openWebView", false)
        case .copyText: return ("copyText", false)
        default: return ("", false)
        }
    }

    static func keyboardContent(_ rows: [ReplyMarkupRow], theme: TelegramPresentationTheme, images: KeyboardImages?) -> Value {
        var hasActionAssets = false
        var frames: [Int64: EmojiFrameRegistration] = [:]
        defer { images?.frames = frames }
        let rawRows: [Value] = rows.map { row in
            .list(row.buttons.map { button in
                let (action, singleEmojiURL) = actionKind(button.action)
                hasActionAssets = hasActionAssets || !action.isEmpty
                let id = button.style?.iconFileId
                if let id, frames[id] == nil, let context = images?.context {
                    frames[id] = images?.frames[id] ?? EmojiFrames.register(fileId: id, context: context)
                }
                return .record([
                    "title": .string(button.title), "style": button.style?.color.map { .int(Int($0.rawValue)) } ?? .null,
                    "emojiKey": id.flatMap { frames[$0]?.key }.map(Value.string) ?? .null,
                    "action": .string(action), "singleEmojiURL": .bool(singleEmojiURL)
                ])
            })
        }
        guard rows.contains(where: { !$0.buttons.isEmpty }) else { return .record(["rows": .list(rawRows)]) }

        let colors = theme.colors
        let globalColors = chatInputResolvedTheme(nil).colors
        typealias StyleColor = ReplyMarkupButton.Style.Color
        func ink(_ token: String, _ color: PlatformColor, _ global: PlatformColor) -> Value {
            ["token": .string(token), "hex": .string(color.loomSRGBHex(uppercase: false)),
             "global": .string(global.loomSRGBHex(uppercase: false)), "ink": .string(color.readableInk.loomSRGBHex(uppercase: false))]
        }
        var icons: [String: Value] = [:]
        let prefix = hasActionAssets ? "chatKeyboard:\(UInt(bitPattern: ObjectIdentifier(theme).hashValue)):" : ""
        images?.icons.removeAll(keepingCapacity: true)
        if hasActionAssets {
            let assets = ["url": theme.chat.serviceIcon(.actionUrl, theme: theme), "payment": theme.chat.serviceIcon(.invoice, theme: theme),
                          "share": theme.chat.serviceIcon(.actionShare, theme: theme), "profile": theme.chat.serviceIcon(.actionProfile, theme: theme),
                          "webapp": theme.chat.serviceIcon(.actionWebUrl, theme: theme), "copy": theme.chat.serviceIcon(.actionCopy, theme: theme)]
            for (name, image) in assets { images?.icons[prefix + name] = image }
            icons = assets.mapValues { ["width": loomD($0.systemSize.width), "height": loomD($0.systemSize.height)] }
        }
        return .record([
            "rows": .list(rawRows),
            "track": ink("track", colors.grayForeground, globalColors.grayForeground),
            "text": ink("text", colors.text, globalColors.text),
            "styles": .record(LoomRecord([
                String(StyleColor.primary.rawValue): ink("accent", colors.accent, globalColors.accent),
                String(StyleColor.danger.rawValue): ink("red", colors.redUI, globalColors.redUI),
                String(StyleColor.success.rawValue): ink("green", colors.greenUI, globalColors.greenUI),
            ])),
            "iconPrefix": .string(prefix), "icons": .record(LoomRecord(icons))
        ])
    }

    final class KeyboardImages: LoomImageSource {
        var icons: [String: LoomPixelImage] = [:]
        var frames: [Int64: EmojiFrameRegistration] = [:]
        weak var context: (any AccountContextProtocol)?

        func handles(_ name: String) -> Bool { name.hasPrefix("chatKeyboard:") }

        func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            update(icons[name], false)
            return nil
        }
    }

    static func keyboard(context: any AccountContextProtocol) -> ChatInputPartScreen? {
        guard let provider = context as? LoomUIContextProviding else { return nil }
        let local = KeyboardImages()
        local.context = context
        let images = ChatComposerSceneSources(scene: local)
        images.images = [provider.loomImages].compactMap { $0 }
        return ChatInputPartScreen(.bundled(id: "chat.input.keyboard", bundle: ChatInputPanelBundle.bundle), environment: provider.loomUI, frame: .zero, images: images)
    }

    func updateKeyboard(messageId: EngineMessage.Id, stableVersion: UInt32, rows: [ReplyMarkupRow], interactions: ReplyMarkupInteractions, theme: TelegramPresentationTheme, width: CGFloat, scale: CGFloat) {
        let icons = (images as? ChatComposerSceneSources)?.scene as? KeyboardImages
        let revision = "\(messageId):\(stableVersion)"
        onEvent = { name, args in
            guard name == "partKeyboardPress", args.count == 4, args[3].asString == revision,
                  let row = args[1].asInt, rows.indices.contains(row),
                  let index = args[2].asInt, rows[row].buttons.indices.contains(index) else { return }
            interactions.proccess(rows[row].buttons[index], { _ in })
        }
        let kb: Value = ["width": loomD(width), "scale": loomD(scale), "content": Self.keyboardContent(rows, theme: theme, images: icons), "revision": .string(revision)]
        inCATransaction { _ = handle("update", [kb, 0]) }
    }

    func resizeKeyboard(width: CGFloat, motion: Value) {
        guard case let .record(kb)? = value(of: "kb"), kb["width"] != loomD(width) else { return }
        let next = kb.merging(["width": loomD(width), "scale": loomD(hostWindow?.backingScaleFactor ?? System.backingScale)])
        inCATransaction(animated: motion != .null) { _ = handle("update", [.record(next), motion]) }
    }
}
