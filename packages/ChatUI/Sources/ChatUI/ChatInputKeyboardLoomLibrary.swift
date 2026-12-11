import Cocoa
import TelegramCore
import Postbox
import TGUIKit
import TelegramContext
import TelegramTheme
import Strings
import TelegramUtils
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import PremiumStatusViews
import ShortPeerRow

private func chatInputKeyboardGlobalTheme() -> TelegramPresentationTheme {
    theme
}

enum ChatInputKeyboardLoomLibrary {
    private static func actionKind(_ action: ReplyMarkupButtonAction) -> String {
        switch action {
        case .url: return "url"
        case .payment: return "payment"
        case .switchInline: return "switchInline"
        case .openUserProfile: return "openUserProfile"
        case .openWebApp: return "openWebApp"
        case .openWebView: return "openWebView"
        case .copyText: return "copyText"
        default: return ""
        }
    }

    static func image(_ name: String, theme: TelegramPresentationTheme) -> CGImage? {
        switch name {
        case "url": return theme.chat.chatActionUrl(theme: theme)
        case "payment": return theme.chat.chatInvoiceAction(theme: theme)
        case "share": return theme.chat.chatActionShare(theme: theme)
        case "profile": return theme.chat.chatActionProfile(theme: theme)
        case "webapp": return theme.chat.chatActionWebUrl(theme: theme)
        case "copy": return theme.chat.chatActionCopy(theme: theme)
        default: return nil
        }
    }

    static func color(_ color: NSColor, token: String, global: NSColor?) -> String {
        if let global, color == global {
            return token
        }
        return color.loomDeviceRGBHex(uppercase: false, fallback: token)
    }

    static func content(_ rows: [ReplyMarkupRow], theme: TelegramPresentationTheme, global: TelegramPresentationTheme?) -> Value {
        var hasActionAssets = false
        let rawRows: [Value] = rows.map { row in
            .list(row.buttons.map { button in
                let singleEmojiURL: Bool
                if case let .url(url) = button.action {
                    singleEmojiURL = url.isSingleEmoji
                } else {
                    singleEmojiURL = false
                }
                let action = actionKind(button.action)
                hasActionAssets = hasActionAssets || !action.isEmpty
                return .record([
                    "title": .string(button.title),
                    "style": button.style?.color.map { .int(Int($0.rawValue)) } ?? .null,
                    "emojiFileId": button.style?.iconFileId.map { .int(Int($0)) } ?? .null,
                    "action": .string(action),
                    "singleEmojiURL": .bool(singleEmojiURL),
                ])
            })
        }
        guard rows.contains(where: { !$0.buttons.isEmpty }) else {
            return .record(["rows": .list(rawRows)])
        }

        let colors = theme.colors
        let globalColors = global?.colors
        typealias StyleColor = ReplyMarkupButton.Style.Color
        func swatch(_ value: NSColor, token: String, global: NSColor?) -> Value {
            .record(["fill": .string(color(value, token: token, global: global)), "lightness": .double(Double(value.lightness))])
        }
        var icons: [String: Value] = [:]
        if hasActionAssets {
            for name in ["url", "payment", "share", "profile", "webapp", "copy"] {
                let size = image(name, theme: theme)?.systemSize ?? .zero
                icons[name] = .record(["width": .double(Double(size.width)), "height": .double(Double(size.height))])
            }
        }
        return .record([
            "rows": .list(rawRows),
            "track": .string(color(colors.grayForeground, token: "track", global: globalColors?.grayForeground)),
            "text": .string(color(colors.text, token: "text", global: globalColors?.text)),
            "styles": .record(LoomRecord([
                String(StyleColor.primary.rawValue): swatch(colors.accent, token: "accent", global: globalColors?.accent),
                String(StyleColor.danger.rawValue): swatch(colors.redUI, token: "red", global: globalColors?.redUI),
                String(StyleColor.success.rawValue): swatch(colors.greenUI, token: "green", global: globalColors?.greenUI),
            ])),
            "iconPrefix": .string(hasActionAssets ? "chatKeyboard:\(UInt(bitPattern: ObjectIdentifier(theme).hashValue)):" : ""),
            "icons": .record(LoomRecord(icons)),
        ])
    }

    static func height(rows count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * ReplyMarkupNode.buttonHeight + CGFloat(count - 1) * ReplyMarkupNode.buttonPadding
    }
}

final class ChatInputKeyboardLoomHost {
    private final class Images: LoomImageSource {
        var theme: TelegramPresentationTheme?
        private let fallback: LoomImageSource?
        private weak var context: (any AccountContextProtocol)?

        init(fallback: LoomImageSource?, context: any AccountContextProtocol) {
            self.fallback = fallback
            self.context = context
        }

        func handles(_ name: String) -> Bool {
            name.hasPrefix("chatKeyboard:") || fallback?.handles(name) == true
        }

        func appliesTransforms(_ name: String) -> Bool {
            !name.hasPrefix("chatKeyboard:") && fallback?.appliesTransforms(name) == true
        }

        func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
            if let context, let emoji = LoomAnimatedEmoji.make(id, size: size, tint: tint, context: context) {
                return emoji
            }
            return fallback?.inlineMedia(id, size: size, tint: tint)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            guard name.hasPrefix("chatKeyboard:") else {
                return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
            }
            guard let theme else {
                update(nil, false)
                return nil
            }
            update(ChatInputKeyboardLoomLibrary.image(String(name.split(separator: ":").last ?? ""), theme: theme), false)
            return nil
        }
    }

    private final class State {
        var rows: [ReplyMarkupRow]
        var interactions: ReplyMarkupInteractions
        var revision: String

        init(rows: [ReplyMarkupRow], interactions: ReplyMarkupInteractions, revision: String) {
            self.rows = rows
            self.interactions = interactions
            self.revision = revision
        }
    }

    private struct Applied: Equatable {
        let width: CGFloat
        let scale: CGFloat
        let content: Value
        let revision: String
    }

    let screen: ChatInputPartScreen
    private let state: State
    private let images: Images
    private var width: CGFloat
    private var content: Value
    private var lastApplied: Applied

    var view: NSView { screen.view }

    init?(context: any AccountContextProtocol, rows: [ReplyMarkupRow], interactions: ReplyMarkupInteractions, revision: String, theme: TelegramPresentationTheme, width: CGFloat, scale: CGFloat) {
        guard let provider = context as? LoomUIContextProviding else { return nil }
        let environment = provider.loomUI
        let state = State(rows: rows, interactions: interactions, revision: revision)
        let images = Images(fallback: provider.loomImages, context: context)
        images.theme = theme
        let libraries = LoomLibraries([LoomTelegramLibraries.chatKeyboard])
        libraries.implementAction("chatKeyboard.press") { [weak state] args, _ in
            guard let state, args.count == 3, args[2].asString == state.revision,
                  let row = args[0].asInt, let index = args[1].asInt else { return }
            guard row >= 0, row < state.rows.count, index >= 0, index < state.rows[row].buttons.count else { return }
            state.interactions.proccess(state.rows[row].buttons[index], { _ in })
        }
        let rowCount = rows.count
        let content = ChatInputKeyboardLoomLibrary.content(rows, theme: theme, global: chatInputKeyboardGlobalTheme())
        let frame = NSMakeRect(0, 0, width, ChatInputKeyboardLoomLibrary.height(rows: rowCount))
        let kb: Value = .record(LoomRecord([
            "width": .double(Double(width)),
            "scale": .double(Double(scale)),
            "radius": .double(16),
            "content": content,
            "revision": .string(revision),
        ]))
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.keyboard", bundle: .module), environment: environment, account: nil, frame: frame, state: ["kb": kb], libraries: libraries, images: images) else { return nil }
        self.screen = screen
        self.state = state
        self.images = images
        self.width = width
        self.content = content
        self.lastApplied = Applied(width: width, scale: scale, content: content, revision: revision)
    }

    var height: CGFloat {
        ChatInputKeyboardLoomLibrary.height(rows: state.rows.count)
    }

    func update(rows: [ReplyMarkupRow], interactions: ReplyMarkupInteractions, revision: String, theme: TelegramPresentationTheme, width: CGFloat) {
        state.rows = rows
        state.interactions = interactions
        state.revision = revision
        images.theme = theme
        content = ChatInputKeyboardLoomLibrary.content(rows, theme: theme, global: chatInputKeyboardGlobalTheme())
        self.width = width
        apply()
    }

    func updateWidth(_ width: CGFloat, transition: ContainedViewLayoutTransition = .immediate) {
        guard self.width != width else { return }
        self.width = width
        apply(transition: transition)
    }

    private func apply(transition: ContainedViewLayoutTransition = .immediate) {
        let scale = view.window?.backingScaleFactor ?? System.backingScale
        let applied = Applied(width: width, scale: scale, content: content, revision: state.revision)
        guard applied != lastApplied else { return }
        let resizes = transition.isAnimated && applied.content == lastApplied.content && applied.revision == lastApplied.revision
        lastApplied = applied
        view.frame = NSMakeRect(0, 0, width, height)
        CATransaction.begin()
        CATransaction.setDisableActions(!resizes)
        if resizes {
            _ = screen.handle("resize", [.double(Double(width)), .double(Double(scale)), Self.motion(transition)])
        } else {
            _ = screen.handle("update", [.double(Double(width)), .double(Double(scale)), .double(16), content, .string(state.revision)])
        }
        CATransaction.commit()
    }

    static func revision(for message: Message) -> String {
        "\(message.id):\(message.stableVersion)"
    }

    static func motion(_ transition: ContainedViewLayoutTransition) -> Value {
        ChatInputButtonsLoomMotion.value(transition)
    }
}
