import ChatCore
import LoomCore
import LoomUI
import InputDataUI
import LoomAppKit
import TelegramMedia
import TelegramTheme
import LocalAnimations
import Localization

enum ChatInputBotMenuShared {
    static let height: CGFloat = 40
    static let lottieSize = NSMakeSize(30, 30)
    static let artworkSource = "botmenu:lottie"
}

final class ChatInputBotMenuModel {
    let screen: ChatInputPartScreen
    private let chatInteraction: ChatInteraction
    private let artwork: ChatInputLottieArtworkLayer
    private let glassDrag = ChatInputGlassDrag()
    private var botMenu: ChatPresentationInterfaceState.BotMenu?
    private var hasInput = false
    private var transcribing = false
    private var compact = false
    private var accessibilityLabel = ""
    private var title: LoomRecord?
    private var chatTheme: TelegramPresentationTheme?
    private var theme: TelegramPresentationTheme { chatInputResolvedTheme(chatTheme) }
    private(set) var isVisible = false
    private(set) var glassFrame: NSRect = .zero
    private var size: NSSize = .zero
    private var laidOut = false
    private var lastDocumentFrame: NSRect?

    private var pending = LoomRecord()
    private var off = false
    private var anim = false

    var acceptsInput: Bool { !off }

    init?(chatInteraction: ChatInteraction) {
        guard let environment = (chatInteraction.context as? LoomUIContextProviding)?.loomUI else { return nil }
        let artwork = ChatInputLottieArtworkLayer()
        let layers: LoomHostedLayerFactory = { [weak artwork] element in
            element.style.image == ChatInputBotMenuShared.artworkSource ? artwork : nil
        }
        let frame = NSMakeRect(0, 0, 40, ChatInputBotMenuShared.height)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.botmenu", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: frame, layers: layers) else { return nil }
        self.screen = screen
        self.chatInteraction = chatInteraction
        self.artwork = artwork
        screen.onEvent = { [weak self] name, args in
            guard let self, acceptsInput else { return }
            if name == "partTap" {
                performMenuAction()
            } else if name == "partDrag" {
                let delta = ChatInputButtonsLoomForward.drag(Array(args.dropFirst()))
                drag(dx: delta.dx, dy: delta.dy, ended: delta.ended)
            }
        }
        screen.role = "botmenu"
        off = true
        push(LoomRecord([
            "w": .int(40), "h": .int(40), "fill": .string(ChatInputAccessoryLoomContent.color(.clear)),
            "title": .string(""), "fg": .string(ChatInputAccessoryLoomContent.color(.clear)), "lottie": .bool(false),
            "label": .null,
        ]), transition: .immediate)
    }

    func performMenuAction() {
        guard let botMenu else { return }
        let web: Bool
        if case .webView = botMenu.menuButton { web = true } else { web = false }
        let command = ChatInputRootPlanner.shared.resolve("botMenuCommand", [.record(LoomRecord([
            "web": .bool(web), "revealed": .bool(chatInteraction.presentation.botMenu?.revealed == true),
        ]))], document: screen.documentHost)
        switch command["action"]?.asString {
        case "web":
            if case let .webView(text, url) = botMenu.menuButton {
                chatInteraction.openWebviewFromMenu(buttonText: text, url: url)
            }
        case "commands":
            let revealed = command["revealed"]?.isTruthy == true
            chatInteraction.update {
                $0.updateBotMenu { current in
                    var current = current
                    current?.revealed = revealed
                    return current
                }
            }
        default: break
        }
    }

    func drag(dx: CGFloat, dy: CGFloat, ended: Bool) { glassDrag.drag(dx, dy, ended) }

    func setVisible(_ visible: Bool, animated: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        if visible { laidOut = false }
        let animated = animated && screen.hostWindow != nil
        if !visible, anim != animated {
            anim = animated
            push(pending, transition: .immediate)
            screen.updateNow()
        }
        off = !visible
        anim = animated
        push(pending, transition: .immediate)
    }

    func attach(to document: ChatInputDocumentHost) { screen.attach(to: document, role: "botmenu") }

    func setGlassPress(_ press: @escaping (CATransform3D?, LoomGlassPressMotion) -> Void) {
        glassDrag.press = press
        glassDrag.size = { [weak self] in self?.glassFrame.size ?? NSMakeSize(40, 40) }
    }

    func update(_ botMenu: ChatPresentationInterfaceState.BotMenu, hasInput: Bool, transcribing: Bool, animated: Bool) {
        let previous = self.botMenu
        self.botMenu = botMenu
        self.hasInput = hasInput
        self.transcribing = transcribing
        let webTitle: Value
        if case let .webView(text, _) = botMenu.menuButton { webTitle = .string(text) } else { webTitle = .null }
        let plan = ChatInputRootPlanner.shared.resolve("botMenuPresentation", [.record(LoomRecord([
            "webTitle": webTitle, "revealed": .bool(botMenu.revealed), "previous": previous.map { .bool($0.revealed) } ?? .null,
            "hasInput": .bool(hasInput), "transcribing": .bool(transcribing), "animated": .bool(animated),
            "language": .int(ObjectIdentifier(appCurrentLanguage).hashValue)
        ]))], document: screen.documentHost)
        compact = plan["compact"]?.isTruthy == true
        if case let .record(measured)? = plan["title"] { title = measured } else { title = nil }
        accessibilityLabel = plan["label"]?.asString ?? ""
        if let name = plan["sticker"]?.asString, let sticker = LocalAnimatedSticker(rawValue: name), let data = sticker.data {
            let playPolicy: LottiePlayPolicy = plan["play"]?.isTruthy == true ? .toEnd(from: 0) : .toEnd(from: .max)
            artwork.set(.init(compressed: data, key: .init(key: .bundle(sticker.rawValue + theme.colors.name), size: ChatInputBotMenuShared.lottieSize), cachePurpose: .none, playPolicy: playPolicy, colors: [.init(keyPath: "", color: theme.colors.underSelectedColor)], runOnQueue: .mainQueue()))
        }
    }

    private func geometry(size: NSSize?, animated: Bool) -> LoomRecord {
        ChatInputRootPlanner.shared.resolve("botMenuGeometry", [.record(LoomRecord([
            "width": size.map { loomD($0.width) } ?? .null, "height": size.map { loomD($0.height) } ?? .null,
            "titleWidth": title?["w"] ?? .null, "compact": .bool(compact),
            "laidOut": .bool(laidOut), "animated": .bool(animated),
        ]))], document: screen.documentHost)
    }

    @discardableResult
    func updateLayout(size: NSSize? = nil, transition: ContainedViewLayoutTransition) -> NSSize {
        let frames = geometry(size: size, animated: transition.isAnimated)
        let resolvedSize = size ?? NSMakeSize(CGFloat(frames["desiredWidth"]?.asDouble ?? 0), ChatInputBotMenuShared.height)
        self.size = resolvedSize
        if let seed = ChatInputRootPlanner.rect(frames["seed"]) { push(pill: seed.size, title: nil, transition: .immediate) }
        laidOut = true
        glassFrame = ChatInputRootPlanner.rect(frames["pill"]) ?? .zero
        push(pill: glassFrame.size, title: title, transition: transition)
        return resolvedSize
    }

    private func push(pill: NSSize, title: LoomRecord?, transition: ContainedViewLayoutTransition) {
        push(LoomRecord([
            "w": .double(Double(pill.width)), "h": .double(Double(pill.height)),
            "title": title?["text"] ?? .string(""),
            "titleHeight": title?["h"] ?? .null,
            "lottie": .bool(true), "label": .string(accessibilityLabel),
        ]), transition: transition)
    }

    private func push(_ base: LoomRecord, transition: ContainedViewLayoutTransition) {
        pending = base
        var fields = base
        fields["motion"] = ChatInputButtonsLoomMotion.record(transition)
        fields["off"] = .bool(off)
        fields["anim"] = .bool(anim)
        inCATransaction(animated: transition.isAnimated) { screen.handle("update", [.record(fields)]) }
    }

    func documentFrame(edge: CGFloat, contentY: CGFloat, height: CGFloat) -> NSRect {
        if isVisible || lastDocumentFrame == nil {
            let pill = isVisible && glassFrame.width > 0 ? glassFrame : NSMakeRect(0, 0, 40, ChatInputBotMenuShared.height)
            let rect = NSRect(x: edge, y: contentY + pill.minY, width: pill.width, height: pill.height)
            let frame = ChatInputDocumentLayout.container(rect, height: height)
            if isVisible { lastDocumentFrame = frame }
            return frame
        }
        return lastDocumentFrame ?? .zero
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        if let botMenu {
            update(botMenu, hasInput: hasInput, transcribing: transcribing, animated: false)
            updateLayout(size: size, transition: .immediate)
        }
    }
}
