import Cocoa
import LoomCore
import LoomUI
import TGUIKit
import SwiftSignalKit
import TelegramMedia
import Postbox
import TelegramCore
import TelegramTheme
import LocalAnimations

enum ChatInputBotMenuShared {
    static let height: CGFloat = 40
    static let lottieSize = NSMakeSize(30, 30)

    static func perform(_ botMenu: ChatPresentationInterfaceState.BotMenu, chatInteraction: ChatInteraction) {
        switch botMenu.menuButton {
        case .commands:
            chatInteraction.update {
                $0.updateBotMenu { current in
                    var current = current
                    if let value = current {
                        current?.revealed = !value.revealed
                    }
                    return current
                }
            }
        case let .webView(text, url):
            chatInteraction.openWebviewFromMenu(buttonText: text, url: url)
        }
    }

    static func updateAnimation(_ animationView: LottiePlayerView, botMenu: ChatPresentationInterfaceState.BotMenu, previous: ChatPresentationInterfaceState.BotMenu?, animated: Bool, theme: TelegramPresentationTheme) {
        let sticker: LocalAnimatedSticker
        let playPolicy: LottiePlayPolicy

        switch botMenu.menuButton {
        case .webView:
            sticker = .bot_menu_web_app
        default:
            if botMenu.revealed {
                sticker = .bot_menu_close
            } else {
                sticker = .bot_close_menu
            }
        }

        if previous == nil || previous?.revealed == botMenu.revealed || !animated {
            playPolicy = .toEnd(from: .max)
        } else {
            playPolicy = .toEnd(from: 0)
        }

        if let data = sticker.data {
            animationView.set(.init(compressed: data, key: .init(key: .bundle(sticker.rawValue + theme.colors.name), size: lottieSize), cachePurpose: .none, playPolicy: playPolicy, colors: [.init(keyPath: "", color: theme.colors.underSelectedColor)], runOnQueue: .mainQueue()))
        }
    }

    static func label(_ botMenu: ChatPresentationInterfaceState.BotMenu?) -> String {
        if let botMenu, case let .webView(text, _) = botMenu.menuButton, !text.isEmpty {
            return text
        }
        return L.voiceOver.commonBotMenu
    }

    static func desiredWidth(compact: Bool, title: CGFloat?) -> CGFloat {
        if compact {
            return 40
        }
        if let title {
            return title + 67
        }
        return 60
    }

    static func pill(size: NSSize, compact: Bool, title: CGFloat?) -> NSRect {
        let width: CGFloat
        if let title, !compact {
            width = 50 + title
        } else {
            width = 40
        }
        return NSMakeRect(size.width - width, floor((size.height - height) / 2), width, height)
    }

    static func content(pill: NSSize, title: NSSize?) -> (fill: NSRect, lottie: NSRect, title: NSPoint) {
        let bounds = NSRect(origin: .zero, size: pill)
        let animY = floor((pill.height - lottieSize.height) / 2)
        let lottie: NSRect
        if title != nil {
            lottie = NSMakeRect(5, animY, lottieSize.width, lottieSize.height)
        } else {
            lottie = NSMakeRect(floor((pill.width - lottieSize.width) / 2), animY, lottieSize.width, lottieSize.height)
        }
        let titleOrigin = NSMakePoint(lottie.maxX + 3, floor((pill.height - (title?.height ?? 0)) / 2))
        return (bounds.insetBy(dx: 3, dy: 3), lottie, titleOrigin)
    }
}

final class ChatInputBotMenuLottieControl: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class ChatInputBotMenuModel {
    let host: ChatInputBotMenuLoomHost
    let chatInteraction: ChatInteraction
    private let animationView: LottiePlayerView
    private let glassDrag = ChatInputGlassDrag()
    private var botMenu: ChatPresentationInterfaceState.BotMenu?
    private var compact = false
    private var title: TextViewLayout?
    private var chatTheme: TelegramPresentationTheme?
    private var theme: TelegramPresentationTheme {
        return chatInputResolvedTheme(chatTheme)
    }
    private(set) var isVisible = false
    private(set) var glassFrame: NSRect = .zero
    private var size: NSSize = .zero
    private var laidOut = false
    private var lastDocumentFrame: NSRect?

    var screen: ChatInputPartScreen {
        host.screen
    }

    init?(chatInteraction: ChatInteraction) {
        let animationView = LottiePlayerView(frame: NSRect(origin: .zero, size: ChatInputBotMenuShared.lottieSize))
        let media: LoomNativeControlFactory = { [weak animationView] element, _ in
            guard element.style.image == "botmenu:lottie", let animationView else { return nil }
            return ChatInputBotMenuLottieControl(animationView)
        }
        guard let host = ChatInputBotMenuLoomHost(context: chatInteraction.context, size: NSMakeSize(40, ChatInputBotMenuShared.height), media: media) else { return nil }
        self.host = host
        self.chatInteraction = chatInteraction
        self.animationView = animationView
        host.screen.role = "botmenu"
        host.set(visible: false, animated: false)
        host.onTap = { [weak self] in
            self?.performMenuAction()
        }
        host.onDrag = { [weak self] dx, dy, ended in
            self?.glassDrag.drag(dx, dy, ended)
        }
    }

    func performMenuAction() {
        guard let botMenu else { return }
        ChatInputBotMenuShared.perform(botMenu, chatInteraction: chatInteraction)
    }

    func setVisible(_ visible: Bool, animated: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        if visible {
            laidOut = false
        }
        host.set(visible: visible, animated: animated && host.screen.hostWindow != nil)
    }

    func attach(to document: ChatInputDocumentHost) {
        host.screen.attach(to: document, role: "botmenu")
    }

    func setGlassPress(_ press: @escaping (CATransform3D?, LoomGlassPressMotion) -> Void) {
        glassDrag.press = press
        glassDrag.size = { [weak self] in
            self?.glassFrame.size ?? NSMakeSize(40, 40)
        }
    }

    func update(_ botMenu: ChatPresentationInterfaceState.BotMenu, compact: Bool = false, animated: Bool) {
        let previous = self.botMenu
        self.botMenu = botMenu
        self.compact = compact
        ChatInputBotMenuShared.updateAnimation(animationView, botMenu: botMenu, previous: previous, animated: animated, theme: theme)
        if !compact, case let .webView(text, _) = botMenu.menuButton {
            let layout = TextViewLayout(.initialize(string: text, color: theme.colors.underSelectedColor, font: .medium(.text)))
            layout.measure(width: .greatestFiniteMagnitude)
            title = layout
        } else {
            title = nil
        }
    }

    var desiredSize: NSSize {
        NSMakeSize(ChatInputBotMenuShared.desiredWidth(compact: compact, title: title?.layoutSize.width), ChatInputBotMenuShared.height)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        let titleWidth = title?.layoutSize.width
        if !laidOut, transition.isAnimated, titleWidth != nil, !compact {
            let start = ChatInputBotMenuShared.pill(size: size, compact: true, title: nil)
            push(pill: start.size, title: nil, transition: .immediate)
        }
        laidOut = true
        let pill = ChatInputBotMenuShared.pill(size: size, compact: compact, title: titleWidth)
        glassFrame = pill
        push(pill: pill.size, title: compact ? nil : title, transition: transition)
    }

    private func push(pill: NSSize, title: TextViewLayout?, transition: ContainedViewLayoutTransition) {
        let content = ChatInputBotMenuShared.content(pill: pill, title: title?.layoutSize)
        let layout = ChatInputBotMenuLoomLayout(size: pill, fill: content.fill, title: title?.attributedString.string, titleOrigin: content.title, lottie: content.lottie)
        host.update(layout, fillColor: theme.colors.accent, titleColor: theme.colors.underSelectedColor, label: ChatInputBotMenuShared.label(botMenu), transition: transition)
    }

    func documentFrame(edge: CGFloat, contentY: CGFloat, height: CGFloat) -> NSRect {
        if isVisible || lastDocumentFrame == nil {
            let pill = isVisible && glassFrame.width > 0 ? glassFrame : NSMakeRect(0, 0, 40, ChatInputBotMenuShared.height)
            let rect = NSRect(x: edge, y: contentY + pill.minY, width: pill.width, height: pill.height)
            let frame = ChatInputDocumentLayout.container(rect, height: height)
            if isVisible {
                lastDocumentFrame = frame
            }
            return frame
        }
        return lastDocumentFrame ?? .zero
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        if let botMenu {
            update(botMenu, compact: compact, animated: false)
            updateLayout(size: size, transition: .immediate)
        }
    }
}
