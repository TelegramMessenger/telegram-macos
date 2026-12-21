import LoomUI
import ChatCore
import Cocoa
import HostedRows
import LoomAppKit; import FoundationUtils
import TelegramCore
import TelegramMedia
import Postbox
import SwiftSignalKit
import ChatModeTypes
import InputTextView
import Localization
import InputDataUI
import LoomCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer

// MARK: - Item

public protocol ChatHistoryEmptyPeerRow: AnyObject {
    var bottomObstruction: CGFloat { get set }
}

public class ChatEmptyPeerItem: HostedRowItem, ChatHistoryEmptyPeerRow, ChatHistoryEmptyOverlayItem {

    public enum Metrics {
        public static let textMeasureWidthDefault: CGFloat = 250
        public static let textMeasureWidthWithStandImage: CGFloat = 280
        public static let textMeasureWidthMargin: CGFloat = 80
        public static let containerMinWidth: CGFloat = 300
        public static let containerPadding: CGFloat = 20
        public static let stickerSide: CGFloat = 150
        public static let mediaContentWidth: CGFloat = 300
        static let standImageSmall: CGFloat = 50
        static let standImagePremium: CGFloat = 100
        static let managedBotPreview = NSSize(width: 300, height: 200)
        public static let introInfoWidth: CGFloat = 240
        public static let monoforumXOffset: CGFloat = 40
    }

    public private(set) var text: ChatResizableLabel
    public private(set) var image: Media?
    public private(set) var sticker: TelegramMediaFile?
    public private(set) var premiumRequired: Bool = false
    private(set) var managedBotColors: (top: NSColor, bottom: NSColor)?
    public private(set) var standImage: (CGImage, CGFloat)? = nil
    public private(set) var linkText: TelegramTextLayout?
    public private(set) var introInfo: TelegramTextLayout?

    public let chatInteraction: ChatInteraction
    public let presentation: TelegramPresentationTheme

    private let peerViewDisposable = MetaDisposable()

    public struct TextPillLayout {
        public let textOrigin: CGPoint
        public let contours: [(path: String, frame: CGRect)]
    }

    static func introLineFacts(_ label: TelegramTextLayout) -> Value? {
        let lines = label.lines
        guard !lines.isEmpty else { return nil }
        return .list(lines.map { line in
            .record(["w": .double(line.frame.width), "h": .double(line.frame.height), "y": .double(line.frame.minY)])
        })
    }

    private static let contours = ChatPresentationDocument("chat.history.empty-peer.presentation", bundle: .module)

    public static func connectedPill(lines: Value, width: CGFloat) -> LoomRecord? {
        let input: Value = .record(["lines": lines, "label": .record(["w": .double(width)])])
        guard case let .record(plan)? = contours.value("introPillLayout", [input], slot: "output") else { return nil }
        return plan
    }

    public static func connectedPillLayout(for label: TelegramTextLayout) -> TextPillLayout? {
        guard let lines = introLineFacts(label), let layout = connectedPill(lines: lines, width: label.layoutSize.width),
           let x = layout["textX"]?.asDouble, let y = layout["textY"]?.asDouble,
           let contours = layout["contours"]?.asList else { return nil }
        let paths = contours.compactMap { value -> (path: String, frame: CGRect)? in
            guard case let .record(contour) = value, let path = contour["path"]?.asString,
                  let x = contour["x"]?.asDouble, let y = contour["y"]?.asDouble,
                  let w = contour["w"]?.asDouble, let h = contour["h"]?.asDouble else { return nil }
            return (path, CGRect(x: x, y: y, width: w, height: h))
        }
        guard !paths.isEmpty, paths.count == contours.count else { return nil }
        return TextPillLayout(textOrigin: CGPoint(x: x, y: y), contours: paths)
    }

    public override var stableId: AnyHashable { 0 }
    public override var animatable: Bool { false }
    public override var index: Int { -1000 }
    public override var height: CGFloat { chatHistory?.frame.height ?? initialSize.height }
    public var bottomObstruction: CGFloat = 0
    public static let obstructionGap: CGFloat = 16

    public init(_ initialSize: NSSize, chatInteraction: ChatInteraction, theme: TelegramPresentationTheme) {
        self.chatInteraction = chatInteraction
        self.presentation = theme

        let initial = ChatEmptyPeerItem.makeInitialContent(chatInteraction: chatInteraction, theme: theme)
        self.standImage = initial.standImage
        self.linkText = initial.linkText

        self.text = Self.label(ChatTextSpans(segments: initial.segments, color: theme.colors.text, font: .medium(.text)), alignment: .center,
                               alwaysStaticItems: true, centersOnlyFirstLine: initial.centersOnlyFirstLine)

        super.init(initialSize)

        // Cloud-user refinement: bot info / managed bot / premium-required /
        // business intro. The signal layers cached data + peer + greeting
        // sticker so the view can be patched in place once the data lands.
        if initial.observe {
            subscribeToCloudUserData(theme: theme)
        }
    }

    public func measureText(width: CGFloat) -> TelegramTextLayout {
        text.measure(width: width)
        return text.label
    }

    public func sendSticker() {
        if let sticker = self.sticker {
            self.chatInteraction.sendAppFile(sticker, false, nil, false, nil, nil, nil)
        }
    }

    deinit {
        peerViewDisposable.dispose()
    }

    public func makeEmptyOverlay(frame: NSRect) -> ChatHistoryEmptyOverlay? {
        ChatEmptyPeerOverlay(item: self, frame: frame)?.mount
    }

    public override var accessibilityLabel: String? {
        let spoken = text.value.spoken
        return spoken.isEmpty ? nil : spoken
    }

    private struct Content {
        let segments: [ChatTextSpans.Segment]
        let centersOnlyFirstLine: Bool
        let standImage: (CGImage, CGFloat)?
        let linkText: TelegramTextLayout?
        let compact: Bool
        let observe: Bool
    }

    public static func compactText(chatInteraction: ChatInteraction, presentation: TelegramPresentationTheme) -> LoomCoreTextBackend.Label? {
        let content = makeInitialContent(chatInteraction: chatInteraction, theme: presentation)
        guard content.compact, content.segments.contains(where: { !$0.text.isEmpty }) else { return nil }
        return LoomCoreTextBackend.Label(spans: content.segments.map { .init($0.text, font: $0.font, color: $0.color) }, color: nil)
    }

    public static func paidMessages(chatInteraction: ChatInteraction) -> (peer: Peer, stars: Int64)? {
        guard let peer = chatInteraction.peer, let stars = chatInteraction.presentation.sendPaidMessageStars,
              ChatEmptyPeerPresentation.resolve("paid", facts(chatInteraction))?.isTruthy == true else {
            return nil
        }
        return (peer, stars.value)
    }

    private static func modeFacts(_ mode: ChatMode) -> [String: Value] {
        switch mode {
        case .history: return ["mode": "history"]
        case .preview: return ["mode": "preview"]
        case .scheduled: return ["mode": "scheduled"]
        case .pinned: return ["mode": "pinned"]
        case .thread(.comments): return ["mode": "comments"]
        case .thread(.replies): return ["mode": "replies"]
        case .thread(.topic): return ["mode": "topic"]
        case .thread(.saved), .thread(.savedMessages): return ["mode": "saved"]
        case let .customLink(contents): return ["mode": "link", "link": .string(contents.link)]
        case let .customChatContents(contents):
            var fields: [String: Value] = ["mode": "custom"]
            switch contents.kind {
            case .greetingMessageInput: fields["kind"] = "greeting"
            case .awayMessageInput: fields["kind"] = "away"
            case let .quickReplyMessageInput(shortcut):
                fields["kind"] = "quickReply"
                fields["shortcut"] = .string(shortcut)
            case .welcomeMessages: fields["kind"] = "welcome"
            case .searchHashtag: fields["kind"] = "hashtag"
            case .htmlDemo: fields["kind"] = "html"
            case .aiAssistant: fields["kind"] = "assistant"
            }
            if let note = contents.emptyNote {
                fields["note"] = .record(["title": .string(note.title), "text": .string(note.text)])
            }
            return fields
        }
    }

    private static func facts(_ interaction: ChatInteraction) -> [String: Value] {
        let presentation = interaction.presentation
        let peer = interaction.peer
        var fields = modeFacts(interaction.mode)
        fields["peer"] = peer.map { .string($0.displayTitle) }
        fields["inaccessible"] = .bool(presentation.isNotAccessible)
        fields["channel"] = .bool(peer?.isChannel == true)
        fields["secret"] = .bool(interaction.peerId.namespace == Namespaces.Peer.SecretChat)
        fields["cloudUser"] = .bool(interaction.peerId.namespace == Namespaces.Peer.CloudUser)
        fields["group"] = .bool(peer?.isGroup == true || peer?.isSupergroup == true)
        fields["creator"] = .bool(peer?.groupAccess.isCreator == true)
        fields["hasThread"] = .bool(presentation.chatLocation.threadId != nil)
        fields["groupLimit"] = .int(Int(presentation.limitConfiguration.maxSupergroupMemberCount))
        fields["stars"] = presentation.sendPaidMessageStars.map { .int(Int($0.value)) }
        fields["restriction"] = presentation.peer?.restrictionText(interaction.interactionContext.contentSettings).map(Value.string)
        if let cached = presentation.cachedData as? CachedUserData, case let .known(intro) = cached.businessIntro {
            fields["hasIntro"] = .bool(intro != nil)
        }
        return fields
    }

    private static func makeInitialContent(chatInteraction: ChatInteraction, theme: TelegramPresentationTheme) -> Content {
        let plan = ChatEmptyPeerPresentation.record("initial", facts(chatInteraction))
        let segments = Self.segments(plan, theme: theme, openManager: nil)
        let icon: TelegramThemeImage? = switch plan?["image"]?.asString {
        case "greeting": .iconBusinessChatGreetings
        case "away": .iconBusinessChatAway
        case "quickReply": .iconBusinessChatQuickReply
        case "link": .iconChatLinksToChat
        default: nil
        }
        return Content(
            segments: segments,
            centersOnlyFirstLine: plan?["firstLineOnly"] != .bool(false),
            standImage: icon.map { (standImage($0, theme: theme), Metrics.standImageSmall) },
            linkText: plan?["link"]?.asString.map { TelegramTextLayout(LoomCoreTextBackend.Label($0, font: .medium(.text), color: theme.colors.text)) },
            compact: plan?["compact"]?.isTruthy == true,
            observe: plan?["observe"]?.isTruthy == true
        )
    }

    static func segments(_ plan: LoomRecord?, theme: TelegramPresentationTheme, openManager: (() -> Void)?) -> [ChatTextSpans.Segment] {
        (plan?["parts"]?.asList ?? []).compactMap { part -> ChatTextSpans.Segment? in
            guard case let .record(part) = part, let text = part["text"]?.asString, !text.isEmpty else { return nil }
            let strong = part["strong"]?.isTruthy == true
            let regular: NSFont = strong ? .medium(.text) : .normal(.text)
            switch part["style"]?.asString {
            case "gap": return .init(text, font: regular)
            case "body": return .init(text, color: theme.colors.text, font: regular)
            case "bold": return .init(text, color: theme.colors.text, font: strong ? .medium(.text) : .bold(.text))
            case "secondary": return .init(text, color: theme.colors.grayText, font: regular)
            case "privacy": return .init(text, color: theme.colors.grayText, font: strong ? .medium(.text) : .normal(.short))
            case "restricted": return .init(text, color: theme.chatServiceItemTextColor, font: .medium(.text))
            case "managerLink":
                return .init(text, color: theme.colors.link, font: regular, link: openManager.map { open in LinkHooks.shared.callbackLink("", { _ in open() }) })
            default: return .init(text, color: theme.colors.text, font: .medium(.text))
            }
        }
    }

    static func label(_ spans: ChatTextSpans, alignment: NSTextAlignment, alwaysStaticItems: Bool = false, centersOnlyFirstLine: Bool = false) -> ChatResizableLabel {
        let paragraph = spans.paragraph
        return ChatResizableLabel(paragraph.spans, interactions: LinkHooks.shared.globalLinkExecutor(), alwaysStaticItems: alwaysStaticItems) { width in
            paragraph.layout(width: width, alignment: alignment, centersOnlyFirstLine: centersOnlyFirstLine)
        }
    }

    private static func standImage(_ image: TelegramThemeImage, theme: TelegramPresentationTheme) -> CGImage {
        let tint = theme.colors.isDark ? theme.colors.text : theme.colors.accent
        return TelegramThemeHooks.shared.image(image).precomposed(tint)
    }

    private func subscribeToCloudUserData(theme: TelegramPresentationTheme) {
        let context = chatInteraction.interactionContext

        typealias PeerData = TelegramEngine.EngineData.Item.Peer

        let cachedData = Signal<CachedPeerData?, NoError>.single(chatInteraction.presentation.cachedData)
            |> then(context.engine.data.subscribe(PeerData.CachedData(id: chatInteraction.peerId)))
            |> deliverOnMainQueue
        let peer = Signal<Peer?, NoError>.single(chatInteraction.presentation.mainPeer)
            |> then(context.engine.data.subscribe(PeerData.Peer(id: chatInteraction.peerId)) |> map { $0?._asPeer() })
            |> deliverOnMainQueue
        let sticker = Signal<FoundStickerItem?, NoError>.single(nil)
            |> then(context.engine.stickers.randomGreetingSticker() |> deliverOnMainQueue)
        let managerPeer: Signal<Peer?, NoError> = cachedData |> mapToSignal { cached in
            guard let managerId = (cached as? CachedUserData)?.botManagerId else { return .single(nil) }
            return context.engine.data.get(PeerData.Peer(id: managerId)) |> map { $0?._asPeer() } |> deliverOnMainQueue
        }

        peerViewDisposable.set(combineLatest(queue: .mainQueue(), cachedData, peer, sticker, managerPeer).start(next: { [weak self] cached, peer, sticker, managerPeer in
            self?.updateProfile(cached: cached as? CachedUserData, peer: peer, greetingSticker: sticker, managerPeer: managerPeer, theme: theme)
        }))
    }

    private func updateProfile(cached: CachedUserData?, peer: Peer?, greetingSticker: FoundStickerItem?, managerPeer: Peer?, theme: TelegramPresentationTheme) {
        let intro: TelegramBusinessIntro?
        if let cached, case let .known(value) = cached.businessIntro {
            intro = value
        } else {
            intro = nil
        }
        let context = chatInteraction.interactionContext
        let peerId = chatInteraction.peerId
        let markdownValues = LoomMarkdownTemplate()
        let facts: [String: Value] = [
            "hasCachedUser": .bool(cached != nil),
            "mode": chatInteraction.mode == .history ? "history" : "other",
            "title": peer.map { .string($0.displayTitle) } ?? .null,
            "name": peer.map { .string($0.compactDisplayTitle) } ?? .null,
            "restricted": .bool(peer?.restrictionInfo != nil),
            "scam": .bool(peer?.isScam == true),
            "fake": .bool(peer?.isFake == true),
            "description": cached?.botInfo.map { .string($0.description) } ?? .null,
            "about": cached?.about.map(Value.string) ?? .null,
            "managed": .bool(cached?.botManagerId != nil),
            "manager": managerPeer.map { .string($0.displayTitle) } ?? .null,
            "requiresPremium": .bool(cached?.flags.contains(.premiumRequired) == true),
            "premium": .bool(context.isPremium),
            "intro": intro.map { .record(["title": .string($0.title), "text": .string($0.text), "hasSticker": .bool($0.stickerFile != nil)]) } ?? .null,
            "introName": intro.flatMap { _ in peer.map { .string(markdownValues.insert($0.compactDisplayTitle)) } } ?? .null
        ]
        guard let plan = ChatEmptyPeerPresentation.record("profile", facts) else { return }
        if let variant = plan["variant"]?.asString {
            var segments = Self.segments(plan, theme: theme, openManager: {
                ChatHistoryUIHooks.shared.pushEditPeerInfo(context, peerId)
            })
            if plan["detectLinks"]?.isTruthy == true { segments = profileLinks(segments, theme: theme) }
            var spans = ChatTextSpans(segments: segments, color: theme.colors.text, font: .medium(.text))

            self.managedBotColors = nil
            switch variant {
            case "bot":
                if let botInfo = cached?.botInfo { self.image = botInfo.video ?? botInfo.photo }
                self.standImage = nil
            case "managed":
                spans = spans.replacingFirst(">", with: .icon("Icon_GeneralNext", color: theme.colors.link, font: .normal(.text)))
                self.standImage = nil
                self.managedBotColors = theme.colors.peerColors(Int(peerId.id._internalGetInt64Value() % 7))
            case "premium":
                self.premiumRequired = true
                self.standImage = (Self.standImage(.iconChatPremiumRequired, theme: theme), Metrics.standImagePremium)
            case "intro":
                self.sticker = plan["greetingSticker"]?.isTruthy == true ? greetingSticker?.file : intro?.stickerFile
                if let template = plan["intro"]?.asString {
                    self.introInfo = Self.introInfo(template, markdownValues: markdownValues, theme: theme)
                }
            default:
                break
            }
            let alignment: NSTextAlignment = plan["left"]?.isTruthy == true ? .left : .center
            self.text = Self.label(spans, alignment: alignment)
        }
        chatHistory?.updateEmptyLayout(transition: .immediate)
    }

    private func profileLinks(_ segments: [ChatTextSpans.Segment], theme: TelegramPresentationTheme) -> [ChatTextSpans.Segment] {
        let chatInteraction = self.chatInteraction
        let links = ChatHistoryLink.linkValues(in: segments.map(\.text).joined(), type: [.Url, .Mention, .Hashtag, .BotCommand], context: chatInteraction.interactionContext,
                                               openInfo: chatInteraction.openInfo, hashtag: { hashtag in
            chatInteraction.interactionContext.bindings.globalSearch(hashtag, nil, nil)
        }, command: chatInteraction.sendPlainText, applyProxy: chatInteraction.applyProxy, dotInMention: false)
        return ChatTextSpans.linking(segments, links: links, color: theme.colors.link)
    }

    static func introInfo(_ template: String, markdownValues: LoomMarkdownTemplate, theme: TelegramPresentationTheme) -> TelegramTextLayout {
        let composer = ChatTextComposer()
        LoomMarkdown.forEachLinkRun(template, keepUnmatchedBrackets: false) { text, target in
            composer.append(string: text, color: target == nil ? theme.colors.text : theme.colors.accent, font: .normal(.text))
        }
        composer.detectBoldColorInString(with: .medium(.text))
        composer.substitute(markdownValues)
        return composer.spans(color: theme.colors.text).paragraph.layout(width: Metrics.introInfoWidth, alignment: .center).selectable(interactions: LinkHooks.shared.globalLinkExecutor())
    }
}

enum ChatEmptyPeerPresentation {
    private static let source = LoomScreenSource.bundled(id: "chat.history.empty-peer.presentation", bundle: .module)

    static func record(_ name: String, _ facts: [String: Value]) -> LoomRecord? {
        guard case let .record(record)? = resolve(name, facts) else { return nil }
        return record
    }

    static func resolve(_ name: String, _ facts: [String: Value]) -> Value? {
        guard let document = try? source.bundledDocument() else { return nil }
        let runtime = LoomRuntime(document: document, environment: Language(), trust: .app)
        guard runtime.handle(name, [.record(facts)]) else { return nil }
        return runtime.value(of: "output")
    }

    private final class Language: LoomEnvironment {
        func localized(_ key: String) -> String { translate(key: key, []) }

        func formatted(_ key: String, _ arguments: [Value]) -> String? {
            translate(key: key, arguments.map { argument -> CVarArg in
                if case let .int(number) = argument { return number }
                return argument.text
            })
        }
    }
}
