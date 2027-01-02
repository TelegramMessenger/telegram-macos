import Foundation
import ChatCore
import TelegramCore
import PlatformServices
import TelegramContext
import TelegramTheme
import Strings
import InputDataUI
import LoomApp
import TelegramUtils

extension ChatPresentationInterfaceState {
    func replyKeyboard(in document: ChatInputDocumentHost?) -> LoomRecord {
        guard let message = keyboardButtonsMessage, let markup = message.replyMarkup else { return LoomRecord() }
        return ChatInputRootPlanner.shared.resolve("replyKeyboardAppearance", [
            .int(markup.rows.count), .bool(markup.flags.contains(.persistent)),
            .string(message.id.description),
            interfaceState.messageActionsState.closedButtonKeyboardMessageId.map { .string($0.description) } ?? .null,
            .bool(state == .normal)
        ], document: document)
    }
}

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

    static func keyboardContent(_ rows: [ReplyMarkupRow], theme chatTheme: TelegramPresentationTheme, images: KeyboardImages?) -> Value {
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

        let colors = chatTheme.colors
        let globalColors = appAppearance.presentation.colors
        typealias StyleColor = ReplyMarkupButton.Style.Color
        func ink(_ token: String, _ color: PlatformColor, _ global: PlatformColor) -> Value {
            ["token": .string(token), "hex": .string(color.loomSRGBHex(uppercase: false)),
             "global": .string(global.loomSRGBHex(uppercase: false)), "ink": .string(color.readableInk.loomSRGBHex(uppercase: false))]
        }
        var icons: [String: Value] = [:]
        let prefix = hasActionAssets ? "chatKeyboard:\(UInt(bitPattern: ObjectIdentifier(chatTheme).hashValue)):" : ""
        images?.icons.removeAll(keepingCapacity: true)
        if hasActionAssets {
            let assets = ["url": chatTheme.chat.serviceIcon(.actionUrl, theme: chatTheme), "payment": chatTheme.chat.serviceIcon(.invoice, theme: chatTheme),
                          "share": chatTheme.chat.serviceIcon(.actionShare, theme: chatTheme), "profile": chatTheme.chat.serviceIcon(.actionProfile, theme: chatTheme),
                          "webapp": chatTheme.chat.serviceIcon(.actionWebUrl, theme: chatTheme), "copy": chatTheme.chat.serviceIcon(.actionCopy, theme: chatTheme)]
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
        return ChatInputPartScreen(kind: "keyboard", state: [:], images: images)
    }

    func updateKeyboard(messageId: EngineMessage.Id, stableVersion: UInt32, rows: [ReplyMarkupRow], interactions: @escaping (ReplyMarkupButton) -> Void, theme: TelegramPresentationTheme, width: CGFloat, scale: CGFloat) {
        let icons = (images as? ChatComposerSceneSources)?.scene as? KeyboardImages
        let revision = "\(messageId):\(stableVersion)"
        onEvent = { name, args in
            guard name == "partKeyboardPress", args.count == 4, args[3].asString == revision,
                  let row = args[1].asInt, rows.indices.contains(row),
                  let index = args[2].asInt, rows[row].buttons.indices.contains(index) else { return }
            interactions(rows[row].buttons[index])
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
