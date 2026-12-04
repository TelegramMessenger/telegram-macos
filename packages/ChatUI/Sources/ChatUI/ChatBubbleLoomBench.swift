#if DEBUG || LOOM_BENCH
import Cocoa
import CoreText
import HostedRows
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import ThemeSettings
import ColorPalette
import ChatHistoryModel
import ChatModeTypes
import LoomCore
import LoomUI
import InputDataUI
import Reactions
import TelegramMediaResources
import InAppSettings

public enum ChatBubbleCorpus {
    public static let base: Int32 = 1_700_000_000
    public static let cycle: Int32 = 12
    public static let unreadTail: Int32 = 6
    static let authors: [Bool] = [false, false, false, true, true, false, true, false, false, true, true, true]
    static let edited: Set<Int32> = [3, 8]

    public static func position(_ i: Int32) -> Int32 { (i - 1) % cycle }

    public static func isOutgoing(_ i: Int32) -> Bool { authors[Int(position(i))] }

    public static func isEdited(_ i: Int32) -> Bool { edited.contains(position(i)) }

    public static func timestamp(_ i: Int32) -> Int32 {
        base + ((i - 1) / cycle) * 3 * 3600 + position(i) * 60
    }

    public static func groupAuthor(_ i: Int32) -> Int {
        let run = Int((i - 1) / cycle)
        return position(i) == 8 ? (run + 1) % 3 : run % 3
    }

    public static func text(_ i: Int32) -> String {
        switch position(i) {
        case 0: return "Short \(i)"
        case 1: return "Message \(i): a longer line of text that wraps onto a second and a third line inside the bubble, so the bubble is as wide as it can be and the time sits under the last line."
        case 2: return "See https://telegram.org for details, message \(i)"
        case 3: return "Edited \(i)"
        case 4: return "Outgoing \(i) with a few more words"
        case 5: return "Line one of \(i)\nLine two\nok"
        case 6: return "Link at the end \(i): https://t.me/telegram"
        case 7: return "Ok \(i)"
        case 8: return "A link https://telegram.org/blog and an edit, message \(i)"
        case 9: return "Paragraph \(i). The quick brown fox jumps over the lazy dog, then it jumps back again and keeps going until the text fills four lines of the bubble at the default width."
        case 10: return "Yes \(i)"
        default: return "Last of the run \(i), long enough that the time moves below the text line"
        }
    }

    public static func editedText(_ i: Int32, long: Bool) -> String {
        long ? "Edited \(i): the text grew into a longer message that wraps onto a second line and moves the time below it" : "Edited \(i)"
    }

    public static func entities(_ text: String) -> [MessageTextEntity] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let string = text as NSString
        return detector.matches(in: text, options: [], range: NSRange(location: 0, length: string.length)).map {
            MessageTextEntity(range: $0.range.location ..< $0.range.location + $0.range.length, type: .Url)
        }
    }

    public static func attributes(_ i: Int32, text: String) -> [MessageAttribute] {
        var attributes: [MessageAttribute] = []
        let entities = entities(text)
        if !entities.isEmpty { attributes.append(TextEntitiesMessageAttribute(entities: entities)) }
        if isEdited(i) { attributes.append(EditedMessageAttribute(date: timestamp(i) + 30, isHidden: false)) }
        return attributes
    }

    public enum Family: String, CaseIterable {
        case text
        case entities
        case reply
        case forward
        case reactions
        case status
        case richtext
        case file
        case music
        case voice
        case round
        case stickers
        case dice
        case bigemoji
        case markup
        case webpage
        case contact
        case poll
        case todo
        case invoice
        case giveaway
        case richdoc
        case photo
        case video
        case gif
        case album
        case paid
        case map
        case captions
        case sending
        case psa
        case via
        case factcheck
        case authorstatus
        case translate
        case restricted
        case bigemojilong
        case search
        case effect
        case transcribe
        case ad
        case rtl

        public static func from(tokens: Set<String>) -> Family {
            allCases.first { $0 != .text && tokens.contains($0.rawValue) } ?? .text
        }

        var families: ChatLoomBubbleFamilies {
            switch self {
            case .text: return []
            case .entities: return [.links, .entities]
            case .reply, .forward: return [.headers, .links, .entities]
            case .reactions: return [.reactions]
            case .status: return [.status]
            case .richtext: return [.richText, .links, .entities]
            case .file: return [.files, .links]
            case .music: return [.music]
            case .voice: return [.voice]
            case .round: return [.roundVideo]
            case .stickers: return [.stickers, .headers, .groups]
            case .dice: return [.dice]
            case .bigemoji, .bigemojilong: return [.bigEmoji]
            case .translate, .search: return [.links, .entities]
            case .effect: return [.effects]
            case .transcribe: return [.voice]
            case .restricted: return []
            case .markup, .webpage, .contact, .poll, .todo, .invoice, .giveaway, .richdoc: return ChatLoomDrawnRichCorpus.families[self] ?? []
            case .photo, .video, .gif, .album, .paid, .map, .captions, .sending, .psa, .via, .factcheck, .authorstatus: return ChatLoomDrawnVisualCorpus.families[self] ?? []
            case .ad: return ChatCompactAdCorpus.families
            case .rtl: return ChatLoomDrawnRTLCorpus.families
            }
        }
    }

    public static let forwardSignature = "Bubble Archive"
    public static let mentionName = "@bubblelab"

    public static func text(_ i: Int32, family: Family) -> String {
        if family == .rtl { return ChatLoomDrawnRTLCorpus.text(i) }
        if let visual = ChatLoomDrawnVisualCorpus.text(i, family: family) { return visual }
        if family == .richtext { return richText(i) }
        if !audioMedia(i, family: family).isEmpty { return position(i) == 3 || (family == .file && [1, 7, 9].contains(position(i))) ? text(i) : "" }
        if let text = stickerText(i, family: family) { return text }
        if let rich = ChatLoomDrawnRichCorpus.text(i, family: family) { return rich }
        guard family == .entities else { return text(i) }
        switch position(i) {
        case 0: return "Bold \(i) and italic words"
        case 1: return "Inline code \(i) in a sentence that wraps onto a second line of the bubble"
        case 2: return "Struck \(i) text"
        case 3: return "Under \(i) line"
        case 4: return "Hello \(mentionName) from \(i)"
        case 5: return "Tag #bubble \(i)"
        case 6: return "Open the docs \(i)"
        case 7: return "Mixed styles \(i) all at once"
        case 8: return "A link https://telegram.org/blog with bold \(i)"
        case 9: return "Struck and underlined \(i) words"
        case 10: return "Plain \(i)"
        default: return "Italic tail \(i) with a few more words"
        }
    }

    private static func range(_ needle: String, in text: String) -> Range<Int>? {
        let found = (text as NSString).range(of: needle)
        guard found.location != NSNotFound else { return nil }
        return found.location ..< found.location + found.length
    }

    public static func entities(_ i: Int32, text: String, family: Family) -> [MessageTextEntity] {
        if family == .richtext { return richEntities(i, text: text) }
        if family == .rtl { return ChatLoomDrawnRTLCorpus.entities(i) }
        var result = entities(text)
        guard family == .entities else { return result }
        func add(_ needle: String, _ type: MessageTextEntityType) {
            if let range = range(needle, in: text) { result.append(MessageTextEntity(range: range, type: type)) }
        }
        switch position(i) {
        case 0:
            add("Bold", .Bold)
            add("italic", .Italic)
        case 1: add("code", .Code)
        case 2: add("Struck", .Strikethrough)
        case 3: add("Under", .Underline)
        case 4: add(mentionName, .Mention)
        case 5: add("#bubble", .Hashtag)
        case 6: add("docs", .TextUrl(url: "https://core.telegram.org"))
        case 7:
            add("Mixed", .Bold)
            add("styles", .Italic)
            add("all at once", .Underline)
        case 8: add("bold", .Bold)
        case 9:
            add("Struck", .Strikethrough)
            add("underlined", .Underline)
        case 11: add("Italic", .Italic)
        default: break
        }
        return result.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    public static func replyTarget(_ i: Int32, family: Family) -> Int32? {
        if family == .stickers { return [4, 10].contains(position(i)) && i > 2 ? i - 2 : nil }
        if family == .rtl { return ChatLoomDrawnRTLCorpus.replyTarget(i) }
        guard family == .reply, [1, 4, 7, 10].contains(position(i)), i > 2 else { return nil }
        return i - 2
    }

    public static func isForwarded(_ i: Int32, family: Family) -> Bool {
        (family == .forward && [2, 5, 9].contains(position(i))) || ChatLoomDrawnVisualCorpus.isForwarded(i, family: family)
    }

    public static func groupAuthor(_ i: Int32, family: Family) -> Int {
        family == .album ? Int((i - 1) / cycle) % 3 : groupAuthor(i)
    }

    public static func outgoing(_ i: Int32, family: Family) -> Bool {
        ChatLoomDrawnVisualCorpus.outgoingOverride(i, family: family) ?? isOutgoing(i)
    }

    public static func isPinned(_ i: Int32, family: Family) -> Bool {
        (family == .status || ProcessInfo.processInfo.environment["SCREENLAB_PINNED"] == "1") && [3, 8].contains(position(i))
    }

    public static func viewCount(_ i: Int32, family: Family) -> Int? {
        guard family == .status, [0, 4, 6, 10].contains(position(i)) else { return nil }
        return Int(1200 + i * 7)
    }

    public static func availableReactions() -> AvailableReactions {
        func file(_ id: Int64) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                              previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil,
                              attributes: [], alternativeRepresentations: [])
        }
        func icon(_ id: Int64, name: String, color: NSColor) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalBundleResource(name: name, ext: "", color: color),
                              previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil,
                              attributes: [], alternativeRepresentations: [])
        }
        let icons: [(String, NSColor)] = [(NSImage.addTemplateName, NSColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1)), (NSImage.bookmarksTemplateName, NSColor(srgbRed: 0.9, green: 0.2, blue: 0.3, alpha: 1)),
                                          (NSImage.actionTemplateName, NSColor(srgbRed: 0.95, green: 0.5, blue: 0.1, alpha: 1)), (NSImage.goRightTemplateName, NSColor(srgbRed: 0.9, green: 0.75, blue: 0.1, alpha: 1)),
                                          (NSImage.refreshTemplateName, NSColor(srgbRed: 0.5, green: 0.3, blue: 0.8, alpha: 1))]
        let values = ["👍", "❤", "🔥", "😁", "🎉"].enumerated().map { index, emoji in
            let base = Int64(9_100_000 + index * 10)
            let still = icon(base + 2, name: icons[index].0, color: icons[index].1)
            return AvailableReactions.Reaction(isEnabled: true, isPremium: false, value: .builtin(emoji), title: emoji, staticIcon: icon(base, name: icons[index].0, color: icons[index].1), appearAnimation: file(base + 1),
                                               selectAnimation: still, activateAnimation: file(base + 3), effectAnimation: file(base + 4), aroundAnimation: nil, centerAnimation: nil)
        }
        return AvailableReactions(hash: 1, reactions: values)
    }

    static let attachmentReactions = ProcessInfo.processInfo.environment["SCREENLAB_ATTACHMENT_REACTIONS"] == "1"
    static let cardReactions = ProcessInfo.processInfo.environment["SCREENLAB_CARD_REACTIONS"] == "1"

    public static func reactions(_ i: Int32, family: Family) -> ReactionsMessageAttribute? {
        guard family == .reactions || (attachmentReactions && (family == .file || family == .voice))
                || (cardReactions && [.contact, .poll, .todo, .giveaway].contains(family)) else { return nil }
        let values: [MessageReaction]
        switch position(i) {
        case 0: values = [MessageReaction(value: .builtin("👍"), count: 2, chosenOrder: nil)]
        case 1: values = ["👍", "❤", "😁", "🎉", "🤔", "🔥", "👀"].enumerated().map { MessageReaction(value: .builtin($0.element), count: $0.offset == 0 ? 12 : 1, chosenOrder: nil) }
        case 3: values = [MessageReaction(value: .builtin("❤"), count: 1, chosenOrder: 0)]
        case 6: values = [MessageReaction(value: .builtin("👍"), count: 3, chosenOrder: nil), MessageReaction(value: .builtin("🔥"), count: 1, chosenOrder: 0)]
        case 9: values = [MessageReaction(value: .builtin("😁"), count: 5, chosenOrder: nil), MessageReaction(value: .builtin("👍"), count: 2, chosenOrder: nil), MessageReaction(value: .builtin("🎉"), count: 1, chosenOrder: 0)]
        default: return nil
        }
        return ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: values, recentPeers: [], topPeers: [])
    }

    public static let translationLang = "de"

    public static func effect(_ i: Int32, family: Family) -> EffectMessageAttribute? {
        guard family == .effect, i % 3 != 1 else { return nil }
        return EffectMessageAttribute(id: i % 3 == 0 ? 42 : 43)
    }

    public static func transcribeState(_ messages: [Message], family: Family) -> [MessageId: TranscribeAudioState] {
        guard family == .transcribe else { return [:] }
        var result: [MessageId: TranscribeAudioState] = [:]
        for message in messages {
            switch position(message.id.id) % 6 {
            case 0, 1: result[message.id] = .revealed(true)
            case 2: result[message.id] = .revealed(false)
            case 4: result[message.id] = .loading
            default: break
            }
        }
        return result
    }

    public static func transcription(_ i: Int32, family: Family) -> AudioTranscriptionMessageAttribute? {
        guard family == .transcribe else { return nil }
        switch position(i) % 6 {
        case 0: return AudioTranscriptionMessageAttribute(id: Int64(i), text: "Short transcript \(i)", isPending: false, didRate: false, error: nil)
        case 1: return AudioTranscriptionMessageAttribute(id: Int64(i), text: "A longer transcript \(i) of the voice message that wraps onto several lines under the waveform", isPending: false, didRate: false, error: nil)
        case 4: return AudioTranscriptionMessageAttribute(id: Int64(i), text: "Partial \(i)", isPending: true, didRate: false, error: nil)
        case 5: return AudioTranscriptionMessageAttribute(id: Int64(i), text: "Collapsed \(i)", isPending: false, didRate: false, error: nil)
        default: return nil
        }
    }

    public static func searchState(_ messages: [Message], family: Family) -> SearchMessagesResultState? {
        guard family == .search else { return nil }
        return SearchMessagesResultState("line", messages.filter { $0.id.id % 4 != 3 })
    }

    public static func translationLoading(_ i: Int32) -> Bool { ProcessInfo.processInfo.environment["SCREENLAB_TRANSLATE_LOADING"] == "1" && position(i) == 4 }

    public static func translation(_ i: Int32, family: Family) -> TranslationMessageAttribute? {
        guard family == .translate, !translationLoading(i), position(i) != 7 else { return nil }
        let text: String
        var entities: [MessageTextEntity] = []
        switch position(i) {
        case 0:
            text = "Übersetzt \(i) mit fetten Wörtern"
            entities = [MessageTextEntity(range: 0 ..< 9, type: .Bold)]
        case 1:
            text = "Eine längere Übersetzung \(i), die auf eine zweite Zeile der Blase umbricht und noch etwas weiter geht"
        case 2:
            text = "Kurz \(i)"
        case 3:
            text = "Siehe https://telegram.org/blog \(i)"
            entities = Self.entities(text)
        default:
            text = "Hallo \(i), wie geht es dir heute?"
        }
        return TranslationMessageAttribute(text: text, entities: entities, toLang: translationLang)
    }

    public static func translateState(_ ids: [MessageId]) -> ChatLiveTranslateContext.State {
        var state = ChatLiveTranslateContext.State.default
        state.canTranslate = true
        state.translate = true
        state.from = "en"
        state.to = translationLang
        for id in ids where translationLoading(id.id) {
            state.result[.Key(id: id, toLang: translationLang)] = .loading(toLang: translationLang)
        }
        return state
    }

    public static func restriction(_ i: Int32, family: Family) -> RestrictedContentMessageAttribute? {
        guard family == .restricted, i % 3 != 1 else { return nil }
        let text = position(i) == 1 ? "This message couldn't be displayed on your device because it violates local laws \(i)." : "Unavailable \(i)"
        return RestrictedContentMessageAttribute(rules: [RestrictionRule(platform: "all", reason: "copyright", text: text)])
    }

    public static func attributes(_ i: Int32, text: String, family: Family, chat: PeerId) -> [MessageAttribute] {
        var attributes: [MessageAttribute] = []
        let entities = entities(i, text: text, family: family)
        if !entities.isEmpty { attributes.append(TextEntitiesMessageAttribute(entities: entities)) }
        if isEdited(i) { attributes.append(EditedMessageAttribute(date: timestamp(i) + 30, isHidden: false)) }
        if let target = replyTarget(i, family: family) {
            attributes.append(ReplyMessageAttribute(messageId: MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: target), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
        }
        if let views = viewCount(i, family: family) { attributes.append(ViewCountMessageAttribute(count: views)) }
        if let reactions = reactions(i, family: family) { attributes.append(reactions) }
        if let translation = translation(i, family: family) { attributes.append(translation) }
        if let restriction = restriction(i, family: family) { attributes.append(restriction) }
        if let effect = effect(i, family: family) { attributes.append(effect) }
        if let transcription = transcription(i, family: family) { attributes.append(transcription) }
        if paidText, chat.namespace != Namespaces.Peer.CloudUser, i % 3 != 0 { attributes.append(PaidStarsMessageAttribute(stars: StarsAmount(value: Int64(i % 7) * 25 + 10, nanos: 0), postponeSending: false)) }
        attributes += ChatLoomDrawnRichCorpus.attributes(i, family: family)
        attributes += ChatLoomDrawnVisualCorpus.attributes(i, family: family)
        if family == .rtl { attributes += ChatLoomDrawnRTLCorpus.attributes(i) }
        attributes += autoremove(i, family: family)
        return attributes
    }

    public static func wallpaper(dark: Bool, kind: String) -> Wallpaper {
        switch kind {
        case "none": return .none
        case "color": return .color(dark ? 0x1C2733 : 0xC8D9B0)
        default: return .gradient(nil, dark ? [0x1B2836, 0x121A22, 0x2A3B4C, 0x15202B] : [0x7FA381, 0xFFF5C5, 0x336F55, 0xFBE37D], 0)
        }
    }

    static let diceStake = ProcessInfo.processInfo.environment["SCREENLAB_DICE_STAKE"] == "1"
    static let paidText = ProcessInfo.processInfo.environment["SCREENLAB_PAID_TEXT"] == "1"

    public static let chatTheme: TelegramPresentationTheme? = {
        if ProcessInfo.processInfo.environment["SCREENLAB_CHAT_THEME"] == "opposite" {
            let dark = !theme.colors.isDark
            let palette = dark ? nightAccentPalette : whitePalette
            let wallpaper: Wallpaper = .gradient(nil, dark ? [0x2B1B36, 0x14121F, 0x3C2A4C, 0x201526] : [0xA3C6E8, 0xFFE9C5, 0x6F9FD3, 0xF7D7E8], 0)
            return generateTheme(palette: palette, cloudTheme: nil, bubbled: theme.bubbled, fontSize: 13, wallpaper: ThemeWallpaper(wallpaper: wallpaper, associated: nil))
        }
        guard ProcessInfo.processInfo.environment["SCREENLAB_CHAT_THEME"] == "1" else { return nil }
        let palette = theme.colors.isDark ? darkPalette : whitePalette
        return generateTheme(palette: palette, cloudTheme: nil, bubbled: theme.bubbled, fontSize: theme.fontSize, wallpaper: theme.wallpaper)
    }()

    public static func setHistoryThemeContext(_ make: @escaping (TelegramPresentationTheme) -> LoomUIContext?) {
        ChatLoomHistoryList.themeContext = make
    }

    public static func applyTheme(dark: Bool, wallpaper kind: String, solidOutgoing: Bool = false, bubbled: Bool = true) {
        let palette = dark ? (solidOutgoing ? monochromeDarkPalette : nightAccentPalette) : dayClassicPalette
        telegramUpdateTheme(generateTheme(palette: palette, cloudTheme: nil, bubbled: bubbled, fontSize: 13, wallpaper: ThemeWallpaper(wallpaper: wallpaper(dark: dark, kind: kind), associated: nil)), animated: false)
    }
}

public final class ChatBubbleLoomBench {
    public enum Mode: String {
        case source
        case host
        case drawn
    }

    public enum VerificationCapacity: Equatable {
        case ordinary
    }

    public let view: NSView
    let history: ChatHistoryViewport
    public var table: NSView { history.view }
    public var measurementHandle: ChatHistoryMeasurementHandle { ChatHistoryMeasurementHandle(history: history) }
    public var measurementObserver: ChatHistoryMeasurementObserver? {
        get { (history as? ChatLoomHistoryModel)?.measurementObserver }
        set { (history as? ChatLoomHistoryModel)?.measurementObserver = newValue }
    }
    public let mode: Mode
    let interaction: ChatInteraction
    let context: any AccountContextProtocol
    var host: ChatLoomHistoryListHost?
    var messages: [Message]
    private var replayMonoforumState: MonoforumUIState?
    let chat: Peer
    let members: [Peer]
    var readUpTo: Int32
    var editLong = false
    var reactStep = 0
    var checkedGolden = false
    public let corpus: ChatBubbleCorpus.Family
    public enum HistoryContext: String {
        case topic, comments, replies, monoforum, monoforumVertical

        var monoforumState: MonoforumUIState? {
            switch self {
            case .monoforum: return .horizontal
            case .monoforumVertical: return .vertical
            default: return nil
            }
        }
    }
    static let fixtureTopic = Message.AssociatedThreadInfo(title: "Release discussion", icon: nil, iconColor: 0, isClosed: false)
    let historyContext: HistoryContext?
    var gradientListener: TableScrollListener?

    public init?(context: any AccountContextProtocol, environment: LoomUIEnvironment, mode: Mode, chat: Peer, members: [Peer], count: Int, size: NSSize, verification: VerificationCapacity? = nil, measures: Bool = false, measurementObserver: ChatHistoryMeasurementObserver? = nil, corpus: ChatBubbleCorpus.Family = .text, families: ChatLoomBubbleFamilies? = nil, historyContext: HistoryContext? = nil) {
        guard historyContext == nil || !members.isEmpty else { return nil }
        self.mode = mode
        self.context = context
        self.chat = chat
        self.members = members
        self.corpus = corpus
        self.historyContext = historyContext
        self.readUpTo = Int32(count) - ChatBubbleCorpus.unreadTail
        let root = MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1)
        switch historyContext {
        case .topic, .comments, .replies:
            let thread = ChatReplyThreadMessage(peerId: chat.id, threadId: Int64(root.id), channelMessageId: nil, isChannelPost: historyContext == .comments,
                                               isForumPost: historyContext == .topic, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil,
                                               maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
            let threadMode: ReplyThreadMode = historyContext == .topic ? .topic(origin: root) : historyContext == .comments ? .comments(origin: root) : .replies(origin: root)
            self.interaction = ChatInteraction(chatLocation: .thread(thread), context: context, mode: .thread(mode: threadMode))
        case .monoforum, .monoforumVertical:
            self.interaction = ChatInteraction(chatLocation: .makeSaved(chat.id, peerId: members[0].id, isMonoforum: true), context: context)
        case nil:
            self.interaction = ChatInteraction(chatLocation: .peer(chat.id), context: context,
                                               mode: Self.scheduled ? .scheduled : Self.quickReply ? .customChatContents(contents: ChatBubbleLabContents()) : .history)
        }
        self.view = NSView(frame: size.bounds)
        if let chatTheme = ChatBubbleCorpus.chatTheme {
            let background = BackgroundView(frame: size.bounds)
            background.autoresizingMask = [.width, .height]
            background.backgroundMode = chatTheme.controllerBackgroundMode
            view.addSubview(background)
        }
        let model = ChatLoomHistoryModel()
        model.container.frame = size.bounds
        model.measurementObserver = measurementObserver
        self.history = model
        history.view.autoresizingMask = [.width, .height]
        #if LOOM_BENCH
        if ChatCompactReplyBench.enabled {
            ChatCompactReplyBench.store(mediaBox: context.account.postbox.mediaBox)
        } else if ChatCompactListBench.mixed {
            ChatLoomDrawnVisualCorpus.store((1 ... Int32(48)).flatMap {
                ChatCompactListBench.message($0, chat: chat, me: chat, members: members, albums: true).media
            }, mediaBox: context.account.postbox.mediaBox)
        } else if ChatCompactStickerBench.corpus != nil {
            ChatCompactStickerBench.store(mediaBox: context.account.postbox.mediaBox)
        } else if ChatCompactMediaBench.corpus != nil {
            ChatLoomDrawnVisualCorpus.store((1 ... Int32(48)).flatMap { ChatCompactMediaBench.media($0) ?? [] }, mediaBox: context.account.postbox.mediaBox)
            if ChatCompactMediaBench.reactions {
                context.reactions.installAvailable(ChatBubbleCorpus.availableReactions())
            }
        } else {
            ChatLoomDrawnVisualCorpus.store(corpus, count: Int32(count) + 10, mediaBox: context.account.postbox.mediaBox)
            if ChatBubbleCorpus.fileThumbs, corpus == .file {
                ChatLoomDrawnVisualCorpus.store((1 ... Int32(count) + 10).flatMap { ChatBubbleCorpus.audioMedia($0, family: .file) }, mediaBox: context.account.postbox.mediaBox)
            }
            if corpus == .round {
                ChatLoomDrawnVisualCorpus.store((1 ... Int32(count) + 10).flatMap { ChatBubbleCorpus.audioMedia($0, family: .round) }, mediaBox: context.account.postbox.mediaBox)
            }
        }
        #else
        ChatLoomDrawnVisualCorpus.store(corpus, count: Int32(count) + 10, mediaBox: context.account.postbox.mediaBox)
        #endif
        if corpus == .reactions || ChatBubbleCorpus.attachmentReactions || ChatBubbleCorpus.cardReactions || ProcessInfo.processInfo.environment["SCREENLAB_STICKER_REACTIONS"] == "1" {
            context.reactions.installAvailable(ChatBubbleCorpus.availableReactions())
        }
        self.messages = []
        if let path = ProcessInfo.processInfo.environment["SCREENLAB_REPLAY_DUMP"], let replay = ChatCompactUnsupportedDump.load(path, me: me) {
            messages = replay.messages
            replayMonoforumState = replay.monoforumState
        } else {
            for id in 1 ... Int32(count) {
                messages.append(message(id, text: ChatBubbleCorpus.text(id, family: corpus)))
            }
        }
        view.addSubview(history.view)
        interaction.getGradientOffsetRect = { [weak history, weak view] in
            guard let history, let view else { return .zero }
            let clip = history.clipBounds
            return CGRect(origin: NSPoint(x: clip.minX, y: clip.maxY), size: view.frame.size)
        }
        let gradientListener = TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            self?.followGradients()
        })
        self.gradientListener = gradientListener
        history.addScroll(listener: gradientListener)
        guard mode != .source else { return }
        let shape = ProcessInfo.processInfo.environment["SCREENLAB_BUBBLE_SHAPE"].flatMap(ChatLoomBubbleShape.init(rawValue:)) ?? .direct
        var options = ChatLoomDrawnRows.Options(measures: measures || verification != nil, capturesVerificationGeometry: verification != nil)
        options.families = families ?? corpus.families.union(corpus == .text && historyContext == nil && !Self.createsCompactText(mode) ? [] : [.gradient, .groups])
        #if LOOM_BENCH
        if ChatCompactListBench.mixed { options.families = .all }
        #endif
        guard let model = history as? ChatLoomHistoryModel, let host = ChatLoomHistoryListHost(model: model, context: context, environment: environment, bubbleShape: mode == .drawn ? shape : nil, drawnOptions: options) else { return nil }
        self.host = host
        if let chatTheme = ChatBubbleCorpus.chatTheme { host.list.updateTheme(chatTheme) }
        let items = makeItems(messages)
        host.model.merge(with: ChatHistoryTransition(deleted: [], inserted: items.enumerated().map { ($0.offset, $0.element) }, updated: [], animated: false, state: .down(false)))
    }

    public func savedHistory() -> (interaction: ChatInteraction, entries: [ChatHistoryEntry]) {
        let presentation = ChatBubbleCorpus.chatTheme ?? theme
        let interaction = ChatInteraction(chatLocation: .makeSaved(context.peerId, peerId: chat.id), context: context,
                                          mode: .thread(mode: .saved(origin: .init(peerId: chat.id, namespace: 0, id: 0))), isPeerSavedMessages: true)
        let history = messages.map {
            MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false))
        }
        let entries: [ChatHistoryEntry] = messageEntries(history, renderType: presentation.bubbled ? .bubble : .list, groupingPhotos: true,
                                                         chatTheme: presentation, accountPeerId: context.peerId).reversed()
        return (interaction, entries)
    }

    public var drawnRows: Int { host?.list.drawnRows?.registered.count ?? 0 }
    public var hostedRows: Int { host?.list.drawnRows.map { $0.realizedCount - drawnRows } ?? history.count }
    public var emptyCompactRows: Int {
        guard let list = host?.list, let drawn = list.drawnRows else { return 0 }
        return drawn.realizedKeys.filter { key in
            guard drawn.registration(for: key) == nil, let item = list.item(for: key), item is ChatHistoryMessageRow else { return false }
            let cls: AnyClass = item.viewClass()
            return cls == HostedRowView.self
        }.count
    }
    public var unrealizedRows: Int { host?.list.drawnRows.map { history.count - $0.realizedCount } ?? 0 }
    public var playbackCensus: (players: Int, playing: Int, playingOutside: Int, playingOffscreen: Int) {
        guard let list = host?.list, let drawn = list.drawnRows, let root = list.loomView else { return (0, 0, 0, 0) }
        return drawn.playbackCensus(in: root)
    }
    public var hostTextScope: String? { host?.list.drawnRows?.scope }
    public var compactHostedReport: String {
        let views = host?.list.compactHostedViews ?? 0
        let decisions = host?.list.drawnRows?.compactHostedCount ?? 0
        let unsupported = ChatHistoryLegacyProbe.unsupportedRows.values.reduce(0, +)
        let share = messages.isEmpty ? 0 : unsupported * 100 / messages.count
        return "compactHosted=\(views + decisions) compactHostedViews=\(views) compactHostedDecisions=\(decisions) [\(host?.list.drawnRows?.compactHostedReport ?? "")] \(ChatHistoryLegacyProbe.report) unsupportedShare=\(share)%\(share > 20 ? " UNSUPPORTED-HEAVY" : "")"
    }
    public var hostTextReport: String { host?.list.drawnRows?.report ?? "registry=0 cost=0" }
    public var hostTextProbe: ChatBubbleRegistryProbe? { host?.list.drawnRows.map { ChatBubbleRegistryProbe($0.registry) } }
    public var hasAdmissionRejects: Bool {
        guard let drawn = host?.list.drawnRows else { return false }
        return drawn.textRejects != 0 || drawn.generationRejects != 0 || drawn.imageRejects != 0
    }
    public var fitsCommittedTextBudget: Bool {
        guard let drawn = host?.list.drawnRows else { return false }
        return drawn.registry.count <= drawn.committedEntryLimit && drawn.registry.cost <= drawn.committedCostLimit
    }
    public var registeredTextIDs: [String] {
        host?.list.drawnRows?.registered.values.flatMap { $0.registrations.map(\.id) } ?? []
    }

    public func probes() -> [(String, () -> Bool)] {
        var result: [(String, () -> Bool)] = [
            ("bench", { [weak self] in self != nil }),
            ("view", { [weak view] in view != nil }),
            ("table", { [weak history] in history != nil }),
            ("interaction", { [weak interaction] in interaction != nil })
        ]
        if let host {
            let list = host.list
            result += [
                ("host", { [weak host] in host != nil }),
                ("list", { [weak list] in list != nil }),
                ("loomView", { [weak loomView = list.loomView] in loomView != nil })
            ]
            if let drawn = list.drawnRows {
                result += [
                    ("drawnRows", { [weak drawn] in drawn != nil }),
                    ("images", { [weak images = drawn.images] in images != nil }),
                    ("registry", { [weak registry = drawn.registry] in registry != nil })
                ]
            }
        }
        return result
    }

    var me: Peer {
        TelegramUser(id: context.peerId, accessHash: nil, firstName: "Lab", lastName: "User", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    public func followGradients() {
        _ = interaction.getGradientOffsetRect()
        history.enumerateVisibleViews(with: { view in
        })
    }

    var isBroadcast: Bool {
        if let channel = chat as? TelegramChannel, case .broadcast = channel.info { return true }
        return false
    }

    static let groupTags = ProcessInfo.processInfo.environment["SCREENLAB_GROUP_TAGS"] == "1"

    func channelAttributes(_ i: Int32, base: [MessageAttribute]) -> [MessageAttribute] {
        var attributes = base
        if ProcessInfo.processInfo.environment["SCREENLAB_CARD_BUTTONS"] == "1", [.contact, .poll, .todo, .photo, .album, .captions, .video].contains(corpus),
           isBroadcast || !ChatBubbleCorpus.outgoing(i, family: corpus), let rows = ChatLoomDrawnRichCorpus.markupRows(i),
           !attributes.contains(where: { $0 is ReplyMarkupMessageAttribute }) {
            attributes.append(ReplyMarkupMessageAttribute(rows: rows, flags: [.inline], placeholder: nil))
        }
        if (chat.id == context.peerId && ChatBubbleCorpus.isForwarded(i, family: corpus) || chat.id == repliesPeerId && !ChatBubbleCorpus.outgoing(i, family: corpus)), i % 3 != 0 {
            attributes.append(SourceReferenceMessageAttribute(messageId: MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777_001)),
                                                                                    namespace: Namespaces.Message.Cloud, id: i)))
        }
        if Self.groupTags, chat.isSupergroup || chat.isGroup, !ChatBubbleCorpus.outgoing(i, family: corpus) {
            if i % 2 == 0 { attributes.append(ParticipantRankMessageAttribute(rank: i % 4 == 0 ? "A+" : "member tag")) }
            if i % 3 == 0 { attributes.append(BoostCountMessageAttribute(count: Int(i % 6 == 0 ? 2 : 1))) }
        }
        guard isBroadcast else { return attributes }
        if !attributes.contains(where: { $0 is ViewCountMessageAttribute }) {
            attributes.append(ViewCountMessageAttribute(count: Int(1_200 + i * 37)))
        }
        if i % 3 == 0, corpus != .rtl {
            attributes.append(AuthorSignatureMessageAttribute(signature: ["Alice Bubble", "Bob", "Carol Lab"][Int(i / 3) % 3]))
        }
        if let channel = chat as? TelegramChannel, case let .broadcast(info) = channel.info, info.flags.contains(.hasDiscussionGroup) {
            let counts: [Int32] = [0, 1, 7, 12, 128, 1_234, 3, 0, 45]
            let count = counts[Int(i) % counts.count]
            let latest = count == 0 ? [] : Array(members.prefix(Int(i % 4)).map(\.id))
            attributes.append(ReplyThreadMessageAttribute(count: count, latestUsers: latest, commentsPeerId: nil,
                                                          maxMessageId: count > 0 ? 40 : nil, maxReadMessageId: i % 2 == 0 ? 20 : 40))
        }
        return attributes
    }

    func author(_ i: Int32, outgoing: Bool? = nil, album: Bool = false) -> Peer {
        if isBroadcast {
            if let channel = chat as? TelegramChannel, case let .broadcast(info) = channel.info, info.flags.contains(.messagesShouldHaveProfiles), !members.isEmpty {
                return members[ChatBubbleCorpus.groupAuthor(i, family: corpus) % members.count]
            }
            return chat
        }
        if outgoing ?? ChatBubbleCorpus.outgoing(i, family: corpus) { return me }
        if ProcessInfo.processInfo.environment["SCREENLAB_BOT_AUTHOR"] == "1", i % 2 == 1 { return ChatLoomDrawnVisualCorpus.bot }
        if chat is TelegramUser { return chat }
        if chat is TelegramSecretChat, let member = members.first { return member }
        if corpus == .authorstatus || ProcessInfo.processInfo.environment["SCREENLAB_STATUS_AUTHORS"] == "1" { return ChatLoomDrawnVisualCorpus.statusAuthor(i) }
        return members[ChatBubbleCorpus.groupAuthor(i, family: album ? .album : corpus) % members.count]
    }

    static var scheduled: Bool { ProcessInfo.processInfo.environment["SCREENLAB_SCHEDULED"] == "1" }
    static var quickReply: Bool { ProcessInfo.processInfo.environment["SCREENLAB_QUICK_REPLY"] == "1" }

    func message(_ i: Int32, text: String) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        for member in members { peers[member.id] = member }
        for peer in ChatLoomDrawnRichCorpus.peers { peers[peer.id] = peer }
        for peer in ChatLoomDrawnVisualCorpus.peers { peers[peer.id] = peer }
        let outgoing = !isBroadcast && ChatBubbleCorpus.outgoing(i, family: corpus)
        let includesHiddenForwards = ProcessInfo.processInfo.environment["SCREENLAB_COMPACT_FORWARDS"] == "1"
        let hiddenForward = includesHiddenForwards && i % 2 == 0
            ? MessageForwardInfo(author: nil, source: nil, sourceMessageId: nil, date: ChatBubbleCorpus.timestamp(i) - 86_400,
                                 authorSignature: "Forward Source", psaType: nil, flags: [])
            : nil
        if corpus == .ad, let ad = ChatCompactAdCorpus.message(i, chat: chat, timestamp: ChatBubbleCorpus.timestamp(i)) {
            return ad
        }
        let authorForward = ProcessInfo.processInfo.environment["SCREENLAB_AUTHOR_FORWARDS"] == "1" && !outgoing && !members.isEmpty
            ? MessageForwardInfo(author: members[Int(i) % members.count], source: nil, sourceMessageId: nil, date: ChatBubbleCorpus.timestamp(i) - 86_400,
                                 authorSignature: nil, psaType: nil, flags: [])
            : nil
        #if LOOM_BENCH
        if ChatCompactReplyBench.enabled {
            return ChatCompactReplyBench.message(i, chat: chat, author: author(i), incoming: !outgoing, peers: peers,
                                                 attributes: channelAttributes(i, base: []))
        }
        if let fixture = ChatCompactForwardBench.corpus {
            let forward = ChatCompactForwardBench.forward(i)
            let source = ChatCompactForwardBench.source
            let sender = ChatCompactForwardBench.sender
            peers[source.id] = source
            peers[sender.id] = sender
            let pair = (i - 1) / 2
            let incoming = isBroadcast || pair % 3 != 2
            let author: Peer = incoming ? (isBroadcast || members.isEmpty ? chat : members[Int(pair) % members.count]) : me
            let group = fixture == .text || fixture == .media ? nil : Int64(9_400_000 + pair)
            let text = fixture == .text ? text : fixture == .album && pair % 2 == 1 && i % 2 == 1 ? "An archive photo." : ""
            return Message(stableId: UInt32(i), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: i),
                           globallyUniqueId: nil, groupingKey: group, groupInfo: group.map { MessageGroupInfo(stableId: UInt32($0)) }, threadId: nil,
                           timestamp: ChatBubbleCorpus.timestamp(i), flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [],
                           customTags: [], forwardInfo: forward, author: author, text: text, attributes: channelAttributes(i, base: []),
                           media: ChatCompactForwardBench.media(i), peers: peers, associatedMessages: SimpleDictionary(),
                           associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        if ChatCompactListBench.mixed {
            return ChatCompactListBench.message(i, chat: chat, me: me, members: members, albums: true)
        }
        if let (text, media) = ChatCompactStickerBench.payload(i) {
            return Message(stableId: UInt32(i), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: i),
                           globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: ChatBubbleCorpus.timestamp(i),
                           flags: outgoing ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                           author: author(i), text: text, attributes: channelAttributes(i, base: ChatCompactStickerBench.attributes(i)), media: media, peers: peers, associatedMessages: SimpleDictionary(),
                           associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        if let media = ChatCompactMediaBench.media(i), !media.isEmpty {
            let groupingKey = ChatCompactMediaBench.groupingKey(i)
            let outgoing = !isBroadcast && (ChatCompactMediaBench.outgoing(i) ?? outgoing)
            return Message(stableId: UInt32(i), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: i),
                           globallyUniqueId: nil, groupingKey: groupingKey, groupInfo: groupingKey.map { MessageGroupInfo(stableId: UInt32(truncatingIfNeeded: $0)) },
                           threadId: nil, timestamp: ChatBubbleCorpus.timestamp(i),
                           flags: outgoing ? [] : [.Incoming], tags: ChatBubbleCorpus.isPinned(i, family: .status) && ProcessInfo.processInfo.environment["SCREENLAB_PINNED"] == "1" ? [.pinned] : [], globalTags: [], localTags: [], customTags: [], forwardInfo: groupingKey == nil ? hiddenForward : nil,
                           author: author(i, outgoing: outgoing, album: groupingKey != nil), text: ChatCompactMediaBench.text(i), attributes: channelAttributes(i, base: ChatCompactMediaBench.attributes(i)), media: media, peers: peers, associatedMessages: SimpleDictionary(),
                           associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        #endif
        var associated = SimpleDictionary<MessageId, Message>()
        var associatedIds: [MessageId] = []
        if let target = ChatBubbleCorpus.replyTarget(i, family: corpus), let replied = messages.first(where: { $0.id.id == target }) {
            associated[replied.id] = replied
            associatedIds.append(replied.id)
        }
        let forwardInfo = corpus == .rtl ? ChatLoomDrawnRTLCorpus.forwardInfo(i) : ChatBubbleCorpus.isForwarded(i, family: corpus)
            ? MessageForwardInfo(author: nil, source: nil, sourceMessageId: nil, date: ChatBubbleCorpus.timestamp(i) - 86_400, authorSignature: ChatBubbleCorpus.forwardSignature, psaType: ChatLoomDrawnVisualCorpus.psaType(i, family: corpus), flags: [])
            : authorForward ?? hiddenForward
        let tags: MessageTags = ChatBubbleCorpus.isPinned(i, family: corpus) ? [.pinned] : []
        let groupingKey = ChatLoomDrawnVisualCorpus.groupingKey(i, family: corpus)
        var attributes = channelAttributes(i, base: ChatBubbleCorpus.attributes(i, text: text, family: corpus, chat: chat.id)) + (Self.scheduled ? [OutgoingScheduleInfoMessageAttribute(scheduleTime: ChatBubbleCorpus.timestamp(i), repeatPeriod: [nil, 86400, 7 * 86400, 60, 12345][Int(i) % 5])] : [])
        if ProcessInfo.processInfo.environment["SCREENLAB_INVERT_MEDIA"] == "1" {
            attributes.append(InvertMediaMessageAttribute())
        }
        if historyContext == .topic, i > 1, !attributes.contains(where: { $0 is ReplyMessageAttribute }) {
            attributes.append(ReplyMessageAttribute(messageId: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
        }
        var media = ChatBubbleCorpus.audioMedia(i, family: corpus) + ChatBubbleCorpus.media(i, family: corpus) + ChatLoomDrawnRichCorpus.media(i, family: corpus, chat: chat.id) + ChatLoomDrawnVisualCorpus.media(i, family: corpus)
        if historyContext == .topic, corpus == .text, i == 1 || i % 9 == 0 {
            let action: TelegramMediaActionType = i == 1 ? .topicCreated(title: Self.fixtureTopic.title, iconColor: 0, iconFileId: nil) : .topicEdited(components: [.isClosed(i % 2 == 0)])
            media = [TelegramMediaAction(action: action)]
            attributes = []
        } else if historyContext?.monoforumState != nil, corpus == .text, i % 7 == 0 {
            attributes = [SuggestedPostMessageAttribute(amount: nil, timestamp: nil, state: .accepted)]
        } else if historyContext?.monoforumState != nil, corpus == .text, i % 4 == 0 {
            let action: TelegramMediaActionType = i % 8 == 0 ? .suggestedPostSuccess(amount: .init(amount: .init(value: 42, nanos: 0), currency: .stars))
                : .suggestedPostRefund(.init(isUserInitiated: true))
            media = [TelegramMediaAction(action: action)]
            attributes = []
        }
        if chat is TelegramSecretChat, corpus == .text, i % 3 == 0 {
            attributes.append(AutoremoveTimeoutMessageAttribute(timeout: i % 2 == 0 ? 30 : 86_400, countdownBeginTime: i % 4 == 0 ? ChatBubbleCorpus.timestamp(i) : nil))
        }
        let flags = ChatLoomDrawnVisualCorpus.messageFlags(i, family: corpus, outgoing: outgoing || Self.scheduled || Self.quickReply)
        var namespace = Namespaces.Message.Cloud
        #if LOOM_BENCH
        switch Self.compactTextState {
        case "summary":
            attributes.append(SummarizationMessageAttribute(fromLang: "en", summary: .init(text: "The meeting moved to Friday.", entities: [])))
        case "sending" where flags.contains(.Unsent):
            namespace = Namespaces.Message.Local
        default:
            break
        }
        #endif
        let threadInfo = historyContext == .topic ? Self.fixtureTopic : nil
        return Message(stableId: UInt32(i), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Self.scheduled ? Namespaces.Message.ScheduledCloud : Self.quickReply ? Namespaces.Message.QuickReplyCloud : namespace != Namespaces.Message.Cloud ? namespace : chat is TelegramSecretChat ? (outgoing ? Namespaces.Message.Local : Namespaces.Message.SecretIncoming) : Namespaces.Message.Cloud, id: i),
                       globallyUniqueId: nil, groupingKey: groupingKey, groupInfo: groupingKey.map { MessageGroupInfo(stableId: UInt32(truncatingIfNeeded: $0)) },
                       threadId: interaction.chatLocation.threadId, timestamp: ChatBubbleCorpus.timestamp(i),
                       flags: flags, tags: tags, globalTags: [], localTags: [], customTags: [],
                       forwardInfo: forwardInfo, author: author(i, outgoing: Self.scheduled || Self.quickReply ? true : nil), text: media.first is TelegramMediaAction ? "" : text, attributes: attributes, media: media,
                       peers: peers, associatedMessages: associated, associatedMessageIds: associatedIds, associatedMedia: [:], associatedThreadInfo: threadInfo, associatedStories: [:])
    }

    #if LOOM_BENCH
    static let compactTextState = ProcessInfo.processInfo.environment["SCREENLAB_COMPACT_TEXT_STATE"]

    func textStateEntries(_ entries: [ChatHistoryEntry]) -> [ChatHistoryEntry] {
        guard Self.compactTextState == "summary" || Self.compactTextState == "translation" else { return entries }
        return entries.map { entry in
            guard case let .MessageEntry(message, index, read, render, item, forward, data) = entry else { return entry }
            let summarize: ChatLiveTranslateContext.State.SummarizeResult? = Self.compactTextState == "summary" ? .complete(toLang: nil) : nil
            let translate: ChatLiveTranslateContext.State.Result? = Self.compactTextState == "translation" ? .loading(toLang: "en") : nil
            let additional = MessageEntryAdditionalData(chatTheme: theme, translate: translate, summarize: summarize)
            return .MessageEntry(message, index, read, render, item, forward, .init(data.location, additional, data.autoPlay, isFakeMessage: data.isFakeMessage, isBelow: data.isBelow))
        }
    }
    #endif

    func legacyItem(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, counts: Bool) -> HostedRowItem {
        if counts {
            ChatHistoryLegacyProbe.noteLegacy(entry, interaction: interaction)
        }
        return HostedRowItem(size, stableId: entry.stableId)
    }

    func goldenScene(width: CGFloat) -> String {
        "chatbubbles w\(Int(width)) \(theme.bubbled ? "bubbled" : "list") chat\(chat.id.toInt64()) \(corpus.rawValue) \(historyContext?.rawValue ?? "history") count\(messages.count)\(theme.colors.isDark ? " night" : "")"
    }

    func makeItems(_ slice: [Message]) -> [HostedRowItem] {
        let fullBuild = slice.count == messages.count
        let presentation = ChatBubbleCorpus.chatTheme ?? theme
        #if LOOM_BENCH
        let effects = ChatCompactStickerBench.effects ?? (corpus == .effect ? ChatCompactStickerBench.textEffects : nil)
        let autoplay = ChatCompactListBench.mixed ? ChatCompactListBench.autoplay : nil
        #else
        let effects: AvailableMessageEffects? = nil
        let autoplay: AutoplayMediaPreferences? = nil
        #endif
        let ranks: CachedChannelAdminRanks?
        if ProcessInfo.processInfo.environment["SCREENLAB_COMPACT_RANKS"] == "1", let member = members.first {
            ranks = CachedChannelAdminRanks(ranks: [member.id: .admin("Moderator")])
        } else {
            ranks = nil
        }
        let top = historyContext == .topic || historyContext == .comments || historyContext == .replies ? slice.first.flatMap { $0.id.id == 1 ? [$0] : nil } : nil
        let historyMessages = (top == nil ? slice[...] : slice.dropFirst()).map {
            MessageHistoryEntry(message: $0, isRead: $0.flags.contains(.Incoming) || $0.id.id <= readUpTo, location: nil, monthLocation: nil,
                                attributes: MutableMessageHistoryEntryAttributes(authorIsContact: true))
        }
        var entries = messageEntries(historyMessages, location: historyContext == nil ? .peer(chat.id) : interaction.chatLocation, dayGrouping: true, renderType: theme.bubbled ? .bubble : .list,
                                     includeBottom: false, ranks: ranks, groupingPhotos: true, autoplayMedia: autoplay, searchState: ChatBubbleCorpus.searchState(slice, family: corpus), topFixedMessages: top, chatTheme: presentation, transribeState: ChatBubbleCorpus.transcribeState(slice, family: corpus), translate: corpus == .translate || ProcessInfo.processInfo.environment["SCREENLAB_TRANSLATE_ALL"] == "1" || (corpus == .richdoc && ChatLoomDrawnRichText.corpusRest == "translate") ? ChatBubbleCorpus.translateState(slice.map(\.id)) : nil, peer: historyContext == nil ? nil : chat,
                                     messageEffects: effects,
                                     quoteRevealed: Set(slice.compactMap { message in ChatBubbleCorpus.revealedQuote(message.id.id, family: corpus).map { QuoteMessageIndex(messageId: message.id, index: $0) } }),
                                     monoforumState: historyContext?.monoforumState ?? replayMonoforumState, accountPeerId: context.peerId)
        #if LOOM_BENCH
        if Self.compactTextState == "sending" {
            _ = interaction.sendFlightActive.swap(true)
        }
        if (Self.compactTextState == "summary" || Self.compactTextState == "translation"),
           ProcessInfo.processInfo.environment["SCREENLAB_OFFSCREEN"] == "1" {
        }
        entries = textStateEntries(entries)
        #endif
        let width = history.frame.width
        let size = NSMakeSize(width, 800)
        let separators = mode == .drawn ? ChatLoomHistorySeparatorItem.makeForLab(size, entries: entries, interaction: interaction, presentation: presentation) : [:]
        #if LOOM_BENCH
        let replyCorpus = ChatCompactReplyBench.enabled
        #else
        let replyCorpus = false
        #endif
        let useCompact = !replyCorpus || Self.createsCompactText(mode)
        let attachments: [ChatHistoryEntryId: ChatCompactAttachmentItem]
        if mode == .drawn, useCompact {
            let interaction = self.interaction
            attachments = ChatCompactAttachmentItem.prepare {
                var result: [ChatHistoryEntryId: ChatCompactAttachmentItem] = [:]
                for entry in entries {
                    guard ChatCompactAttachmentItem.isAttachmentEntry(entry) else { continue }
                    result[entry.stableId] = ChatCompactAttachmentItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
                }
                return result
            }
        } else {
            attachments = [:]
        }
        let environment = ProcessInfo.processInfo.environment
        let compact = Self.createsCompactText(mode)
        let compactCards = mode == .drawn && useCompact && environment["SCREENLAB_COMPACT_CARDS"] != "0"
        let interaction = self.interaction
        let threadRows: [ChatHistoryEntryId: HostedRowItem]
        if historyContext != nil, compact {
            let preparedRows = Atomic<[ChatHistoryEntryId: HostedRowItem]>(value: [:])
            let ready = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async {
                let rows = entries.reduce(into: [ChatHistoryEntryId: HostedRowItem]()) { rows, entry in
                    if let content = ChatLoomHistoryHeaderItem.Content(entry: entry, topic: interaction.mode.isTopicMode, presentation: presentation) {
                        let prepared = ChatLoomHistoryHeaderItem.Prepared(content: content, rowWidth: width)
                        rows[entry.stableId] = ChatLoomHistoryHeaderItem(size, entry: entry, prepared: prepared, interaction: interaction)
                    } else if let service = ChatLoomHistoryServiceItem.make(size, entry: entry, interaction: interaction, presentation: presentation) {
                        rows[entry.stableId] = service
                    }
                }
                _ = preparedRows.swap(rows)
                ready.signal()
            }
            ready.wait()
            threadRows = preparedRows.with { $0 }
        } else {
            threadRows = [:]
        }
        let items = entries.reversed().map { entry -> HostedRowItem in
            if mode == .drawn, useCompact {
                let compact: ChatCompactStickerLocationRow? = ChatCompactStickerItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
                    ?? ChatCompactLocationItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
                if let compact {
                    _ = compact.makeSize(width)
                    return compact
                }
            }
            let card = compactCards && attachments[entry.stableId] == nil ? ChatCompactCardItem.make(size, entry: entry, interaction: interaction, presentation: presentation) : nil
            let text = compact && card == nil && attachments[entry.stableId] == nil ? ChatCompactTextItem(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: nil) : nil
            let media: HostedRowItem?
            if mode == .drawn, useCompact {
                media = (ChatCompactMediaItem.make(size, entry: entry, interaction: interaction, presentation: theme) as HostedRowItem?)
                    ?? (ChatCompactGroupedAudioItem.make(size, entry: entry, interaction: interaction, presentation: presentation) as HostedRowItem?)
                    ?? ChatCompactMediaAudioItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
            } else {
                media = nil
            }
            if replayMonoforumState != nil || ProcessInfo.processInfo.environment["SCREENLAB_REPLAY_DUMP"] != nil {
                var replayed: HostedRowItem?
                let done = DispatchSemaphore(value: 0)
                DispatchQueue.global().async { replayed = ChatLoomHistoryItems.item(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: nil); done.signal() }
                done.wait()
                _ = replayed!.makeSize(width)
                return replayed!
            }
            let item: HostedRowItem = media ?? (attachments[entry.stableId] as HostedRowItem?) ?? (separators[entry.stableId] as HostedRowItem?) ?? threadRows[entry.stableId] ?? card ?? text
                ?? (mode == .drawn && useCompact ? ChatCompactUnsupportedItem.make(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: nil) : nil)
                ?? legacyItem(size, entry: entry, interaction: interaction, presentation: presentation, counts: mode == .drawn && useCompact)
            _ = item.makeSize(width)
            return item
        }
        if fullBuild, !checkedGolden, mode == .drawn, ChatCompactFrameGolden.isCheckEnabled {
            checkedGolden = true
            ChatCompactFrameGolden.check(items, width: width, scene: goldenScene(width: width))
        } else if fullBuild, !checkedGolden, mode == .drawn, ChatCompactFrameGolden.isRecordEnabled {
            checkedGolden = true
            ChatCompactFrameGolden.recordMissing(items, width: width, scene: goldenScene(width: width))
        }
        return items
    }

    static func createsCompactText(_ mode: Mode) -> Bool {
        mode == .drawn && ProcessInfo.processInfo.environment["SCREENLAB_NO_COMPACT"] == nil
    }

    func rebuilt(_ ids: [Int32]) -> [(Int, HostedRowItem)] {
        var result: [(Int, HostedRowItem)] = []
        for id in ids {
            guard let position = messages.firstIndex(where: { $0.id.id == id }) else { continue }
            let slice = Array(messages[max(0, position - 1) ... min(messages.count - 1, position + 1)])
            let messageId = messages[position].id
            for item in makeItems(slice) where (item as? ChatHistoryMessageRow)?.message?.id == messageId {
                if let current = history.item(stableId: item.stableId) {
                    result.append((current.index, item))
                }
            }
        }
        return result
    }

    func merge(_ transition: ChatHistoryTransition) {
        history.merge(with: transition)
    }

    public func append() {
        let id = Int32(messages.count + 1)
        messages.append(message(id, text: ChatBubbleCorpus.text(id, family: corpus)))
        let items = makeItems(Array(messages.suffix(2)))
        guard let item = items.first else { return }
        merge(ChatHistoryTransition(deleted: [], inserted: [(0, item)], updated: [], animated: true, state: .none(nil), grouping: true))
    }

    public func toggleRead() {
        let count = Int32(messages.count)
        let tail = count - ChatBubbleCorpus.unreadTail
        readUpTo = readUpTo >= count ? tail : count
        let ids = messages.map { $0.id.id }.filter { $0 > tail && ChatBubbleCorpus.isOutgoing($0) }
        merge(ChatHistoryTransition(deleted: [], inserted: [], updated: rebuilt(ids), animated: true, state: .none(nil)))
    }

    public func edit() {
        edit(showLabel: true, textOverride: nil)
    }

    func edit(showLabel: Bool, textOverride: String?, messageID: Int32? = nil) {
        guard let position = messages.lastIndex(where: { message in
            messageID.map { $0 == message.id.id } ?? ChatBubbleCorpus.isOutgoing(message.id.id)
        }) else { return }
        let target = messages[position]
        editLong.toggle()
        let id = target.id.id
        let text = textOverride ?? ChatBubbleCorpus.editedText(id, long: editLong)
        var attributes = ChatBubbleCorpus.attributes(id, text: text, family: corpus, chat: chat.id).filter { !($0 is EditedMessageAttribute) }
        if showLabel {
            attributes.append(EditedMessageAttribute(date: ChatBubbleCorpus.timestamp(id) + 30, isHidden: false))
        }
        messages[position] = target.withUpdatedText(text).withUpdatedAttributes(attributes)
        merge(ChatHistoryTransition(deleted: [], inserted: [], updated: rebuilt([id]), animated: true, state: .none(nil)))
    }

    public func prepareReactions() {
        context.reactions.installAvailable(ChatBubbleCorpus.availableReactions())
    }

    private var reactionTarget: Int32? {
        let replied = messages.last { ChatBubbleCorpus.replyTarget($0.id.id, family: corpus) != nil }
        let bare = messages.last { ChatBubbleCorpus.reactions($0.id.id, family: corpus) == nil }
        return (replied ?? bare ?? messages.last)?.id.id
    }

    public func react() {
        guard let id = reactionTarget, let position = messages.firstIndex(where: { $0.id.id == id }) else { return }
        reactStep += 1
        let values: [MessageReaction]
        switch reactStep % 4 {
        case 1: values = [MessageReaction(value: .builtin("❤"), count: 1, chosenOrder: nil)]
        case 2: values = [MessageReaction(value: .builtin("❤"), count: 2, chosenOrder: 0), MessageReaction(value: .builtin("🔥"), count: 1, chosenOrder: nil)]
        case 3: values = []
        default: values = [MessageReaction(value: .builtin("👍"), count: 3, chosenOrder: nil)]
        }
        let target = messages[position]
        var attributes = target.attributes.filter { !($0 is ReactionsMessageAttribute) }
        if !values.isEmpty {
            attributes.append(ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: values, recentPeers: [], topPeers: []))
        }
        messages[position] = target.withUpdatedAttributes(attributes)
        merge(ChatHistoryTransition(deleted: [], inserted: [], updated: rebuilt([id]), animated: true, state: .none(nil)))
    }

    public func reactionPillMismatch() -> String? {
        guard mode == .drawn, let id = reactionTarget, let list = host?.list, let key = fixtureKey(id, in: list),
              let item = list.item(for: key) else { return nil }
        let expected = Set((ChatLoomDrawnReactions.layout(item)?.reactions ?? []).map { "reaction-" + ChatLoomDrawnReactions.id($0.value.value) })
        guard let row = list.realizedRowElement(key: key) else { return "message \(id) is not realized" }
        var drawn = Set<String>()
        row.forEachDescendant { element in
            if expected.contains(element.style.id), element.rendered { drawn.insert(element.style.id) }
        }
        return drawn == expected ? nil : "message \(id) draws pills \(drawn.sorted()) instead of \(expected.sorted())"
    }

    public var scheduledDrawnMeasurementWidth: CGFloat? { host?.scheduledDrawnMeasurementWidth }

    public func isUnpreparedAndUnrealized(_ id: Int32) -> Bool {
        guard let list = host?.list, let key = fixtureKey(id, in: list),
              let owner = list.drawnRows, let loom = list.loomView else { return false }
        return owner.starts[key] == nil && owner.attempts[key] == nil && owner.token(for: key) == nil
            && owner.registration(for: key) == nil && loom.element(id: "m\(key)") == nil
    }

    public func verifyDrawnStructure(messageCount: Int) -> [String] {
        guard let list = host?.list, let owner = list.drawnRows, let loom = list.loomView,
              let lazy = loom.runtime.lazyForEaches.first, case let .list(raw) = loom.runtime.value(of: "rows"),
              raw.count == history.count, list.order.count == history.count,
              lazy.rowCount == history.count, owner.realizedCount < history.count else {
            return ["missing compact drawn rows or lazy retention"]
        }
        var messages = 0
        for (index, value) in raw.enumerated() {
            let tableIndex = raw.count - 1 - index
            let item = history.item(at: tableIndex)
            guard let row = ChatLoomHistoryList.drawnRow(value), row.key == list.order[index],
                  list.item(for: row.key) === item,
                  row.height == max(history.rectOf(index: tableIndex).height, 1) else {
                return ["compact row \(index) does not match the authoritative item, order or height"]
            }
            if item is ChatCompactMediaHostedRow, item.backdorColor.alphaComponent > 0 {
                return ["compact media row \(index) paints an opaque row background over the wallpaper"]
            }
            if (item as? ChatHistoryMessageRow)?.message != nil { messages += 1 }
        }
        let live = Set(lazy.children.compactMap { $0.key.asInt })
        let registered = owner.registered
        let ids = Set(registered.values.flatMap { $0.registrations.map(\.id) })
        guard messages == messageCount, live == owner.realizedKeys,
              owner.attempts.values.reduce(0, +) == owner.starts.values.reduce(0, +) + owner.stagedAttempts,
              owner.attempts.keys.allSatisfy({ owner.starts[$0] != nil }),
              Set(registered.keys).isSubset(of: live),
              ids.count == owner.registry.count,
              ids.allSatisfy({ owner.registry.entry($0) != nil }),
              owner.registry.cost == registered.values.reduce(0, { $0 + $1.cost }),
              owner.admissions > 0, !hasAdmissionRejects else {
            return ["preparation, ownership or exact resource accounting disagreed with the installed rows (\(owner.report))"]
        }
        return []
    }

    public func verifyRetainedFixture(_ id: Int32, settle: () -> Void) -> [String] {
        guard isUnpreparedAndUnrealized(id), let list = host?.list, let key = fixtureKey(id, in: list),
              let owner = list.drawnRows, let loom = list.loomView, let scroll = list.scrollElement,
              let item = list.item(for: key) as? ChatHistoryMessageRow, let expected = item.message?.text,
              item.isIncoming == !ChatBubbleCorpus.isOutgoing(id) else {
            return ["#\(id) was not an authoritative, unprepared row in the first retained window"]
        }
        let oldIDs = Set(registeredTextIDs)
        let admissions = owner.admissions
        let retired = owner.retiredIDs
        let previousUpdate = loom.onUpdate
        var firstBind: Bool?
        loom.onUpdate = { metrics in
            previousUpdate?(metrics)
            guard firstBind == nil, let element = loom.element(id: "m\(key)") else { return }
            guard let row = owner.registration(for: key), let body = row.registrations.first else {
                firstBind = false
                return
            }
            var bound = false
            element.forEachDescendant { part in
                guard part.kind == .text, case let .list(values) = part.style.spans,
                      case let .record(span) = values.first,
                      span["host"]?.asString == body.id, span["gen"]?.asInt == Int(exactly: body.gen) else { return }
                bound = body.isValid(in: owner.registry, palette: loom.theme.identity)
            }
            firstBind = bound && element.kind != .media && owner.starts[key] == 1
        }
        let revealed = loom.reveal(id: "m\(key)", animated: false, flash: false)
        loom.onUpdate = previousUpdate
        guard revealed, firstBind == true, owner.starts[key] == 1, owner.attempts[key] == 1,
              let token = owner.token(for: key), let row = owner.registration(for: key), let body = row.registrations.first,
              let first = visibleFixture(key, in: loom, scroll: scroll), first.kind != .media,
              list.rowView(for: item)?.isHiddenOrHasHiddenAncestor != false,
              visibleText(body, rowKey: key, in: list, accessibleText: expected) else {
            return ["#\(id) did not admit and bind the original drawn body in the synchronous public reveal"]
        }
        settle()
        guard owner.token(for: key) == token, owner.registration(for: key)?.value == row.value,
              visibleText(body, rowKey: key, in: list, accessibleText: expected) else {
            return ["#\(id) did not keep its original body, clip and registration through settle"]
        }
        let canary = "Host text fallback canary"
        let missingID = owner.scope + "/missing"
        let count = owner.registry.count
        let cost = owner.registry.cost
        let ids = Set(registeredTextIDs)
        print("reveal #\(id) neighboringAdmissions=\(owner.admissions - admissions - 1) retiredIDs=\(owner.retiredIDs - retired) neighboringNewIDs=\(ids.subtracting(oldIDs).count - row.registrations.count)")
        let beforeControls = (owner.admissions, owner.retiredIDs, owner.attempts[key])
        let positive = list.verifyBodyFallback(key: key, canary: canary) {
            visibleText(body, rowKey: key, in: list, fallback: canary, accessibleText: expected)
        }
        let negative = list.verifyBodyFallback(key: key, canary: canary, missingID: missingID) {
            visibleText(body, rowKey: key, in: list, spanID: missingID, fallback: canary, accessibleText: canary)
        }
        var failures: [String] = []
        if !positive { failures.append("#\(id) failed to draw registered body ink with its original accessible text") }
        if !negative { failures.append("#\(id) missing-ID control failed to draw and expose the canary") }
        if owner.registry.count != count || owner.registry.cost != cost || Set(registeredTextIDs) != ids
            || owner.registry.entry(missingID) != nil || owner.registry.entry(body.id)?.generation != body.gen
            || owner.token(for: key) != token || (owner.admissions, owner.retiredIDs, owner.attempts[key]) != beforeControls
            || !visibleText(body, rowKey: key, in: list, accessibleText: expected) {
            failures.append("#\(id) canary controls changed resources or failed to restore the original")
        }
        return failures
    }

    func fixtureKey(_ id: Int32, in list: ChatLoomHistoryList) -> Int? {
        list.order.first { (list.item(for: $0) as? ChatHistoryMessageRow)?.message?.id.id == id }
    }

    func visibleFixture(_ key: Int, in loom: LoomView, scroll: Element) -> Element? {
        guard let element = loom.element(id: "m\(key)"), !element.style.hidden,
              loom.rect(of: element).intersects(loom.rect(of: scroll)) else { return nil }
        return element
    }

    func visibleText(_ registration: ChatLoomTextBubble.Registration, rowKey: Int, in list: ChatLoomHistoryList,
                             spanID: String? = nil, fallback: String? = nil, accessibleText: String? = nil, expectedOrigin: CGPoint? = nil) -> Bool {
        guard let loom = list.loomView, let scroll = list.scrollElement,
              let loomLayer = loom.layer, let window = loom.window, let root = window.contentView?.layer,
              let row = visibleFixture(rowKey, in: loom, scroll: scroll), drawnBackdropIsVisible(row, in: loom, scroll: scroll) else { return false }
        let viewport = loomLayer.convert(loom.rect(of: scroll), to: root)
        var installed: Element?
        row.forEachDescendant { part in
            guard part.kind == .text, part.textLayout != nil,
                  case let .list(spans) = part.style.spans, case let .record(span) = spans.first,
                  span["host"]?.asString == (spanID ?? registration.id), span["gen"]?.asInt == Int(exactly: registration.gen),
                  fallback.map({ span["text"]?.asString == $0 }) ?? true,
                  expectedOrigin.map({ part.style.offsetX == $0.x && part.style.offsetY == $0.y }) ?? true,
                  let layer = part.renderObject as? CALayer, let ink = ChatBubbleLayerProbe.inkBounds(layer),
                  ChatBubbleLayerProbe.visibleRect(layer, local: ink, in: root, viewport: viewport) != nil else { return }
            installed = part
        }
        guard let installed else { return false }
        guard let accessibleText else { return true }
        let local = loom.rect(of: installed).intersection(loom.bounds)
        let frame = window.convertToScreen(loom.convert(local, to: nil))
        return (loom.accessibilityChildren() ?? []).contains { child in
            guard let element = child as? NSAccessibilityElement else { return false }
            return element.accessibilityRole() == .staticText && element.accessibilityFrame() == frame
                && element.accessibilityLabel() == accessibleText
        }
    }

    func drawnBackdropIsVisible(_ element: Element, in loom: LoomView, scroll: Element) -> Bool {
        guard let root = loom.window?.contentView?.layer, let loomLayer = loom.layer else { return false }
        let viewport = loomLayer.convert(loom.rect(of: scroll), to: root)
        var visible = false
        element.forEachDescendant { part in
            guard !visible, part.style.mask != .null, let layer = part.renderObject as? CALayer,
                  layer.mask != nil, !layer.isHidden, layer.opacity > 0 else { return }
            var ancestor = layer.superlayer
            while let parent = ancestor, parent !== root { ancestor = parent.superlayer }
            visible = ancestor === root && layer.convert(layer.bounds, to: root).intersects(viewport)
        }
        return visible
    }

    public func scroll(by dy: CGFloat) {
        if let host {
            host.list.scroll(by: -dy)
            return
        }
        history.setClipOrigin(NSMakePoint(0, history.clipBounds.minY + dy), cancel: false)
    }

    public static func user(_ id: Int64, _ first: String, _ last: String) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil, firstName: first, lastName: last, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    public static func group(_ id: Int64, title: String) -> TelegramGroup {
        TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(id)), title: title, photo: [], participantCount: 4, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }
}

public final class ChatBubbleRegistryProbe {
    private weak var registry: LoomHostText?

    init(_ registry: LoomHostText) {
        self.registry = registry
    }

    public var isAlive: Bool { registry != nil }
    public var count: Int { registry?.count ?? 0 }
    public var cost: Int { registry?.cost ?? 0 }

    public func liveIDs(_ ids: [String]) -> Set<String> {
        guard let registry else { return [] }
        return Set(ids.filter { registry.entry($0) != nil })
    }
}

enum ChatBubbleLayerProbe {
    static func isAttached(_ layer: CALayer, to root: CALayer) -> Bool {
        var current: CALayer? = layer
        while let layer = current, layer !== root { current = layer.superlayer }
        return current === root
    }

    static func visibleRect(_ layer: CALayer, local: CGRect, in root: CALayer, viewport: CGRect) -> CGRect? {
        var current: CALayer? = layer
        while let layer = current, layer !== root {
            guard !layer.isHidden, layer.opacity > 0 else { return nil }
            current = layer.superlayer
        }
        guard current === root else { return nil }
        let visible = layer.convert(local, to: root).intersection(viewport)
        return visible.isEmpty ? nil : visible
    }

    static func inkBounds(_ layer: CALayer, within clip: CGRect? = nil) -> CGRect? {
        let bounds = layer.bounds.insetBy(dx: -2, dy: -3).integral
        let sample = bounds.intersection(clip ?? bounds)
        guard !sample.isEmpty else { return nil }
        let scale = max(1, layer.contentsScale)
        let width = Int(ceil(bounds.width * scale)), height = Int(ceil(bounds.height * scale))
        guard (1 ... 2048).contains(width), (1 ... 2048).contains(height),
              let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        bitmap.translateBy(x: 0, y: CGFloat(height))
        bitmap.scaleBy(x: scale, y: -scale)
        bitmap.translateBy(x: -bounds.minX, y: -bounds.minY)
        layer.render(in: bitmap)
        let startX = max(0, Int(ceil((sample.minX - bounds.minX) * scale - 0.5)))
        let startY = max(0, Int(ceil((sample.minY - bounds.minY) * scale - 0.5)))
        let endX = min(width, Int(ceil((sample.maxX - bounds.minX) * scale - 0.5)))
        let endY = min(height, Int(ceil((sample.maxY - bounds.minY) * scale - 0.5)))
        guard endX > startX, endY > startY else { return nil }
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in startY ..< endY {
            for x in startX ..< endX where data[y * bitmap.bytesPerRow + x * 4 + 3] > 2 {
                minX = min(x, minX)
                maxX = max(x, maxX)
                minY = min(y, minY)
                maxY = max(y, maxY)
            }
        }
        guard maxX >= minX else { return nil }
        return CGRect(x: bounds.minX + CGFloat(minX) / scale, y: bounds.minY + CGFloat(minY) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }
}

public final class ChatHistoryMeasurementHandle {
    let history: ChatHistoryViewport

    init(history: ChatHistoryViewport) {
        self.history = history
    }

    public var window: NSWindow? { history.view.window }
    public var frame: NSRect { history.frame }
    public func setFrameSize(_ size: NSSize) { history.view.setFrameSize(size) }
    public var observer: ChatHistoryMeasurementObserver? { (history as? ChatLoomHistoryModel)?.measurementObserver }
}

extension ChatBubbleCorpus {
    static let fileThumbs = ProcessInfo.processInfo.environment["SCREENLAB_FILE_THUMBS"] == "1" || fileMedia
    static let fileMedia = ProcessInfo.processInfo.environment["SCREENLAB_FILE_MEDIA"] == "1"

    public static func audioMedia(_ i: Int32, family: Family) -> [Media] {
        let id = Int64(990_500_000) + Int64(i) * 8
        let attributes: [TelegramMediaFileAttribute]
        let mimeType: String
        var size: Int64?
        switch family {
        case .file where fileMedia && i % 4 == 0:
            attributes = [.FileName(fileName: "Bubble photo \(i).jpg")]
            mimeType = "image/jpeg"
            size = Int64(480_000 + Int(i) * 1_337)
        case .file where fileMedia && i % 4 == 2:
            attributes = [.FileName(fileName: "Bubble clip \(i).mp4")]
            mimeType = "video/mp4"
            size = Int64(4_800_000 + Int(i) * 1_337)
        case .file:
            attributes = [.FileName(fileName: "Bubble report \(i).pdf")]
            mimeType = "application/pdf"
            size = Int64(48_000 + Int(i) * 1_337)
        case .music:
            attributes = [.Audio(isVoice: false, duration: 150 + Int(i), title: "Bubble track \(i)", performer: "Bubble Band", waveform: nil), .FileName(fileName: "track\(i).mp3")]
            mimeType = "audio/mpeg"
            size = 3_400_000
        case .voice, .transcribe:
            let waveform = Data((0 ..< 63).map { UInt8(truncatingIfNeeded: ($0 * 37 + Int(i) * 11) % 251) })
            attributes = [.Audio(isVoice: true, duration: 3 + Int(i) % 40, title: nil, performer: nil, waveform: waveform)]
            mimeType = "audio/ogg"
            size = 24_000
        case .round:
            attributes = [.Video(duration: 6 + Double(i % 20), size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]
            mimeType = "video/mp4"
            size = 600_000
        default:
            return []
        }
        var previews: [TelegramMediaImageRepresentation] = []
        if family == .file, fileThumbs, i % 2 == 0 {
            previews.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 120), resource: LocalFileMediaResource(fileId: id + 1),
                                                             progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
        }
        return [TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                                  previewRepresentations: previews, videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size,
                                  attributes: attributes, alternativeRepresentations: [])]
    }
}

extension ChatBubbleCorpus {
    static let bigEmoji = ["😀", "🎉🎉", "👍", "😎🔥❤️", "🙂", "🚀", "😂😂😂", "🌈", "👋", "🍕🍔", "✨", "🐱"]
    static let bigEmojiLong = ["😀😀😀😀", "🎉🎉🎉🎉🎉", "👍👍👍👍👍👍", "😎🔥❤️🚀🌈✨🐱", "🙂🙂🙂🙂🙂🙂🙂🙂", "🍕🍔🍕🍔🍕🍔🍕🍔🍕🍔🍕🍔", "😂😂😂", "🌈🌈🌈🌈"]

    public static func stickerText(_ i: Int32, family: Family) -> String? {
        switch family {
        case .stickers, .dice: return ""
        case .bigemoji: return bigEmoji[Int(position(i)) % bigEmoji.count]
        case .bigemojilong: return bigEmojiLong[Int(position(i)) % bigEmojiLong.count]
        default: return nil
        }
    }

    public static func media(_ i: Int32, family: Family) -> [Media] {
        switch family {
        case .stickers:
            let id = 7_770_700 + Int64(i)
            let animated = position(i) % 2 == 0
            var attributes: [TelegramMediaFileAttribute] = [.Sticker(displayText: "😀", packReference: nil, maskData: nil),
                                                            .ImageSize(size: PixelDimensions(width: 512, height: 512))]
            attributes.append(.FileName(fileName: animated ? "sticker.tgs" : "sticker.webp"))
            return [TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
                                      resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
                                      immediateThumbnailData: nil, mimeType: animated ? "application/x-tgsticker" : "image/webp", size: nil,
                                      attributes: attributes, alternativeRepresentations: [])]
        case .dice:
            let emoji = ["🎲", "🎯", "🏀", "⚽", "🎳", "🎰"][Int(position(i)) % 6]
            let stake: Int64? = diceStake && i % 2 == 0 ? Int64(i % 5 + 1) * 250_000_000 : nil
            return [TelegramMediaDice(emoji: emoji, tonAmount: stake, value: Int32(position(i) % 6) + 1)]
        default:
            return []
        }
    }
}

final class ChatBubbleLabContents: ChatCustomContentsProtocol {
    let kind: ChatCustomContentsKind = .quickReplyMessageInput(shortcut: "lab")
    let messageLimit: Int? = nil
    var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void = { _ in }
    var historyView: Signal<(MessageHistoryView, ViewUpdateType), NoError> { .never() }
    func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> { .single([]) }
    func deleteMessages(ids: [EngineMessage.Id]) {}
    func editMessage(id: EngineMessage.Id, text: String, media: RequestEditMessageMedia, entities: TextEntitiesMessageAttribute?, webpagePreviewAttribute: WebpagePreviewMessageAttribute?, disableUrlPreview: Bool) {}
    func messagesAtIds(_ ids: [MessageId], album: Bool) -> Signal<[Message], NoError> { .single([]) }
    func loadMore() {}
}
#endif
