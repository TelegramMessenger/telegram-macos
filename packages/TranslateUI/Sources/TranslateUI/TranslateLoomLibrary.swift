import AlertsUI
import AppAnalytics
import ChatUI
import Cocoa
import InAppSettings
import InlineStickerLayer
import InputDataUI
import InstantPageUI
import InputView
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import ObjcUtils
import Postbox
import RichTextEditorCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import Translate

enum TranslateTabMode: String, Equatable {
    case translate
    case style
    case fix
}

struct TranslationStyleItem: Equatable {
    let id: String
    let title: String
    let fileId: Int64
    let reference: TelegramComposeAIMessageMode.CloudStyle.Reference?
    let isAuthor: Bool
    let slug: String?
    let authorId: EnginePeer.Id?
    let cloudStyle: TelegramComposeAIMessageMode.CloudStyle?

    init(id: String, title: String, fileId: Int64, reference: TelegramComposeAIMessageMode.CloudStyle.Reference? = nil, isAuthor: Bool = false, slug: String? = nil, authorId: EnginePeer.Id? = nil, cloudStyle: TelegramComposeAIMessageMode.CloudStyle? = nil) {
        self.id = id
        self.title = title
        self.fileId = fileId
        self.reference = reference
        self.isAuthor = isAuthor
        self.slug = slug
        self.authorId = authorId
        self.cloudStyle = cloudStyle
    }

    var isCustom: Bool {
        if case .custom = reference {
            return true
        }
        return false
    }
}

struct TranslateComposeKey: Hashable {
    let mode: TranslateTabMode
    let toLang: String
    let styleId: String
    let emojify: Bool
    let tone: TelegramComposeAIMessageMode.CloudStyle.Reference?
    var prompt: String = ""
}

struct TranslateComposeResult: Equatable {
    let text: String
    let entities: [MessageTextEntity]
}

struct TranslateLegacyState: Equatable {
    let text: String
    let textEntities: [MessageTextEntity]

    var from: String?
    var to: String
    var tone: TranslationTone = .neutral
    var toneId: String = "neutral"
    var restoredTranslationTone: TelegramComposeAIMessageMode.CloudStyle.Reference?
    var styleId: String = "formal"
    var tones: [TranslationStyleItem] = []
    var styles: [TranslationStyleItem] = []
    var authorNames: [EnginePeer.Id: String] = [:]
    var translated: String?
    var translatedEntities: [MessageTextEntity] = []
    var fromIsRevealed: Bool
    var toIsRevealed: Bool
    var mode: TranslateTabMode = .translate
    var emojify: Bool = false
    var limitExceeded: Bool = false
    var isTranslating: Bool = false
    var cache: [TranslateComposeKey: TranslateComposeResult] = [:]
    var customPrompt: String = ""
    var translatedRich: InstantPage? = nil
    var richCache: [TranslateComposeKey: InstantPage] = [:]
    var canCopy: Bool = true
    var copyRestriction: String? = nil
    var alwaysUse: Bool?
    var restoredStyle: TelegramComposeAIMessageMode.CloudStyle.Reference?

    var translationStyle: TelegramComposeAIMessageMode.CloudStyle.Reference? {
        return restoredTranslationTone ?? (toneId == "neutral" ? nil : .standard(toneId))
    }

    var alwaysUseSettings: ChatAIEditorSettings? {
        switch mode {
        case .translate:
            guard !to.isEmpty else { return nil }
            return ChatAIEditorSettings(kind: .translate, language: to, emojify: emojify, style: translationStyle)
        case .style:
            guard styleId != "prompt", selectedStyle != nil || emojify else { return nil }
            return ChatAIEditorSettings(kind: .style, emojify: emojify, style: selectedStyle)
        case .fix:
            return ChatAIEditorSettings(kind: .fix)
        }
    }

    var canToggleAlwaysUse: Bool {
        guard let alwaysUse else { return false }
        return alwaysUse || alwaysUseSettings != nil
    }

    var selectedStyle: TelegramComposeAIMessageMode.CloudStyle.Reference? {
        guard !styleId.isEmpty else { return nil }
        if let restoredStyle {
            return restoredStyle
        }
        return styles.first(where: { $0.id == styleId })?.reference ?? .standard(styleId)
    }

    var cacheKey: TranslateComposeKey {
        return TranslateComposeKey(mode: mode, toLang: to, styleId: styleId, emojify: emojify, tone: translationStyle, prompt: styleId == "prompt" ? customPrompt : "")
    }

    func translatedAttr(context: any AccountContextProtocol) -> NSAttributedString? {
        if let translated {
            return ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: translatedEntities)], for: translated, message: nil, context: context, fontSize: 13, openInfo: { _, _, _, _ in }, isDark: false, bubbled: false)
        }
        return nil
    }
}

private let lastInputTranslateToLangKey = "translate_input_last_to_lang"
private var defaultTranslationStyles: [TranslationStyleItem] { [
    .init(id: "formal", title: L.translate.styleFormal, fileId: 0, reference: .standard("formal")),
    .init(id: "short", title: L.translate.styleShort, fileId: 0, reference: .standard("short")),
    .init(id: "savage", title: L.translate.styleSavage, fileId: 0, reference: .standard("savage")),
    .init(id: "biblical", title: L.translate.styleBiblical, fileId: 0, reference: .standard("biblical")),
    .init(id: "posh", title: L.translate.stylePosh, fileId: 0, reference: .standard("posh"))
] }

private let translateLangToCountry: [String: String] = [
    "af": "ZA", "sq": "AL", "am": "ET", "ar": "SA", "hy": "AM", "az": "AZ",
    "eu": "ES", "be": "BY", "bn": "BD", "bs": "BA", "bg": "BG", "ca": "ES",
    "zh": "CN", "hr": "HR", "cs": "CZ", "da": "DK", "nl": "NL", "en": "GB",
    "eo": "EU", "et": "EE", "fi": "FI", "fr": "FR", "gl": "ES", "ka": "GE",
    "de": "DE", "el": "GR", "gu": "IN", "ht": "HT", "ha": "NG", "he": "IL",
    "iw": "IL", "hi": "IN", "hu": "HU", "is": "IS", "ig": "NG", "id": "ID",
    "ga": "IE", "it": "IT", "ja": "JP", "jv": "ID", "kn": "IN", "kk": "KZ",
    "km": "KH", "rw": "RW", "ko": "KR", "ku": "IQ", "ky": "KG", "lo": "LA",
    "la": "VA", "lv": "LV", "lt": "LT", "lb": "LU", "mk": "MK", "mg": "MG",
    "ms": "MY", "ml": "IN", "mt": "MT", "mi": "NZ", "mr": "IN", "mn": "MN",
    "my": "MM", "ne": "NP", "no": "NO", "nb": "NO", "ny": "MW", "or": "IN",
    "ps": "AF", "fa": "IR", "pl": "PL", "pt": "PT", "pa": "IN", "ro": "RO",
    "ru": "RU", "sm": "WS", "gd": "GB", "sr": "RS", "sn": "ZW", "sd": "PK",
    "si": "LK", "sk": "SK", "sl": "SI", "so": "SO", "st": "ZA", "es": "ES",
    "su": "ID", "sw": "KE", "sv": "SE", "tg": "TJ", "ta": "IN", "tt": "RU",
    "te": "IN", "th": "TH", "tr": "TR", "tk": "TM", "uk": "UA", "ur": "PK",
    "ug": "CN", "uz": "UZ", "vi": "VN", "cy": "GB", "xh": "ZA", "yi": "IL",
    "yo": "NG", "zu": "ZA"
]

private func translateFlagEmoji(for langCode: String) -> String {
    guard let country = translateLangToCountry[langCode] else { return "🌐" }
    let base: UInt32 = 127397
    let flag = country.unicodeScalars.compactMap { UnicodeScalar(base + $0.value) }.map { String($0) }.joined()
    return flag.isEmpty ? "🌐" : flag
}

private func makeTranslateStyleItem(from cloudStyle: TelegramComposeAIMessageMode.CloudStyle) -> TranslationStyleItem {
    switch cloudStyle.content {
    case let .standard(standard):
        return TranslationStyleItem(id: standard.type, title: standard.title, fileId: standard.emojiFileId ?? 0, reference: cloudStyle.reference, isAuthor: false, slug: nil, authorId: nil, cloudStyle: cloudStyle)
    case let .custom(custom):
        return TranslationStyleItem(id: "custom_\(custom.id)", title: custom.title, fileId: custom.emojiFileId ?? 0, reference: cloudStyle.reference, isAuthor: custom.isCreator, slug: custom.slug, authorId: custom.authorId, cloudStyle: cloudStyle)
    }
}

func translateConfigStyles(from context: any AccountContextProtocol) -> [TranslationStyleItem] {
    if let data = context.appConfiguration.data, let styles = data["ai_compose_styles"] as? [[Any]] {
        let items = styles.compactMap { entry -> TranslationStyleItem? in
            guard entry.count >= 3,
                  let id = entry[0] as? String,
                  let emojiIdStr = entry[1] as? String,
                  let fileId = Int64(emojiIdStr),
                  let title = entry[2] as? String else {
                return nil
            }
            return TranslationStyleItem(id: id, title: title, fileId: fileId, reference: .standard(id))
        }
        if !items.isEmpty {
            return items
        }
    }
    return defaultTranslationStyles
}

func translateBlocks(context: any AccountContextProtocol, from: String?, to: String, blocks: [(String, [MessageTextEntity])], configState: AppConfigTranslateState, tone: TranslationTone = .neutral) -> Signal<(detect: String?, result: String, entities: [MessageTextEntity]), Translate.Error> {
    var signals: [Signal<(detect: String?, result: String, entities: [MessageTextEntity]), Translate.Error>] = []
    for block in blocks {
        switch configState {
        case .enabled:
            signals.append(context.engine.messages.translate(text: block.0, toLang: to, entities: block.1, tone: tone) |> `catch` { error in
                switch error {
                case .tryAlternative:
                    return .single(nil)
                default:
                    #if DEBUG
                    return .single(nil)
                    #endif
                    return .fail(.generic)
                }
            } |> mapToSignal { value in
                if let value = value {
                    return .single((detect: nil, result: value.0, entities: value.1))
                } else {
                    return Translate.translateText(text: block.0, from: from, to: to) |> map {
                        (detect: $0.detect, result: $0.result, entities: [])
                    }
                }
            })
        case .alternative:
            signals.append(Translate.translateText(text: block.0, from: from, to: to) |> map {
                (detect: $0.detect, result: $0.result, entities: [])
            })
        case .disabled, .system:
            continue
        }
    }
    var signal: Signal<(detect: String?, result: String, entities: [MessageTextEntity]), Translate.Error> = .single((detect: nil, result: "", entities: []))
    for (index, blockSignal) in signals.enumerated() {
        let next = index == 0 ? blockSignal : (blockSignal |> delay(2.0, queue: .mainQueue()))
        signal = signal |> mapToSignal { result in
            return next |> map { value in
                var entities: [MessageTextEntity] = []
                for entity in value.entities {
                    var current = entity
                    current.range = entity.range.lowerBound + result.result.length ..< entity.range.upperBound + result.result.length
                    entities.append(current)
                }
                return (detect: value.detect, result.result + value.result, entities: result.entities + entities)
            }
        }
    }
    return signal
}

private final class TranslateStandaloneOriginalText {
    struct Layout {
        let fitsCollapsed: Bool
        let headerSpans: Value?
        let bodySpans: Value?
        let moreSpans: Value?
        let bodyWidth: CGFloat
        let headerHeight: CGFloat
        let moreHeight: CGFloat
    }

    private struct Key: Equatable {
        let theme: TelegramPresentationTheme
        let fromLabel: String
        let fromName: String
        let moreLabel: String
        let revealed: Bool
    }

    let registry = LoomHostText(limit: 3, keepsTextForRegistration: true)
    private let text: String
    private var cached: (key: Key, layout: Layout)?

    init(text: String) {
        self.text = text
    }

    func layout(fromName: String, revealed: Bool, presentation: TelegramPresentationTheme) -> Layout {
        let key = Key(theme: presentation, fromLabel: L.translate.from, fromName: fromName,
                      moreLabel: L.translate.showMore, revealed: revealed)
        if let cached, cached.key == key {
            return cached.layout
        }
        let width: CGFloat = 292
        let regular = presentation.fonts.normal(FontSize.text)
        let medium = presentation.fonts.medium(FontSize.text)
        let colors = presentation.colors
        let header = NSMutableAttributedString(string: key.fromLabel, attributes: [.font: regular, .foregroundColor: colors.listGrayText])
        header.append(NSAttributedString(string: " " + key.fromName, attributes: [.font: medium, .foregroundColor: colors.accent]))
        let rawBody = NSAttributedString(string: text, attributes: [.font: regular, .foregroundColor: colors.text])
        let body = revealed ? rawBody : rawBody.trimNewLinesToSpace
        let fits = revealed || !TextSystem.shapeAttributedParagraph(body, width: width, lineLimit: 2).truncated
        let more = NSAttributedString(string: key.moreLabel, attributes: [.font: medium, .foregroundColor: colors.accent])
        let headerLayout = TextSystem.shapeAttributedText(header, maxWidth: width, alignment: .natural, lineLimit: 1)
        let bodyLayout = TextSystem.shapeAttributedText(body, maxWidth: width, alignment: .natural, lineLimit: revealed ? nil : 2)
        let moreLayout = fits ? nil : TextSystem.shapeAttributedText(more, maxWidth: .greatestFiniteMagnitude, alignment: .natural)
        registry.unregister("fromHeader")
        registry.unregister("fromMore")
        registry.unregister("fromBody")
        let headerSpans = register("fromHeader", text: header.string, layout: headerLayout)
        let moreSpans = register("fromMore", text: more.string, layout: moreLayout)
        let bodySpans: Value? = body.length == 0 ? .list([]) : register("fromBody", text: body.string, layout: bodyLayout)
        let layout = Layout(
            fitsCollapsed: fits,
            headerSpans: headerSpans,
            bodySpans: bodySpans,
            moreSpans: moreSpans,
            bodyWidth: bodyLayout?.size.width ?? width,
            headerHeight: max(16, headerLayout?.size.height ?? 0),
            moreHeight: moreLayout.map { $0.size.height + 2 } ?? 18
        )
        cached = (key, layout)
        return layout
    }

    private func register(_ id: String, text: String, layout: LoomHostTextLayout?) -> Value? {
        guard let layout, let generation = registry.admit([(id: id, layout: layout.withFixedColors())])?.first else { return nil }
        return .list([.record(["text": .string(text), "host": .string(id), "gen": .int(Int(generation))])])
    }
}

enum TranslateLoomLibrary {
    static let richPrefix = "translate.rich:"
    static let collapsedRichHeight: CGFloat = 66

    struct Screen {
        let libraries: LoomLibraries
        let state: [String: Value]
        let hostTextRegistry: LoomHostText?
        let meta: [String: Value]
        let title: String
        let media: LoomNativeControlFactory
        let mediaMeasure: LoomNativeControlMeasure
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
    }

    final class Session {
        let context: any AccountContextProtocol
        let origin: AnalyticsContext
        let draft: ChatTextInputState?
        let configState: AppConfigTranslateState
        let messageId: MessageId?
        let isRichMessage: Bool
        let richPage: InstantPage?
        let onUse: ((NSAttributedString) -> Void)?
        let onSend: ((NSAttributedString) -> Void)?
        let onUseRich: (([Block]) -> Void)?
        let dismissOnly: Bool
        let onToneChanged: ((TranslationTone) -> Void)?
        let translateEntireChatCallback: (() -> Void)?
        let alwaysUsePeerId: PeerId?
        let isInputMode: Bool
        let blocks: [(String, [MessageTextEntity])]

        private let standaloneOriginal: TranslateStandaloneOriginalText?
        private let actionsDisposable = DisposableSet()
        private let requestDisposable = MetaDisposable()
        private let promptRequestDisposable = MetaDisposable()
        private let reloadStyles = ValuePromise<Int32>(0, ignoreRepeated: false)
        private let reloadCounter = Atomic<Int32>(value: 0)
        private let pinnedNewStyleIds = Atomic<[Int64]>(value: [])
        private var state: TranslateLegacyState
        private var translatedRichRevision = 0
        private var subscribers: [Int: (Value) -> Void] = [:]
        private var nextSubscriberId = 0
        private var started = false
        private var richLayoutCache: [String: (width: CGFloat, theme: ObjectIdentifier, layout: InstantPageV2Layout, pageTheme: InstantPageTheme, fullHeight: CGFloat, collapsedHeight: CGFloat)] = [:]
        weak var activeView: LoomView?

        init(context: any AccountContextProtocol, from: String?, toLang: String, text: String, entities: [MessageTextEntity], draft: ChatTextInputState?, canBreak: Bool, configState: AppConfigTranslateState, messageId: MessageId?, isRichMessage: Bool, richMessagePage: InstantPage?, onUse: ((NSAttributedString) -> Void)?, onSend: ((NSAttributedString) -> Void)?, richBlocks: [Block]?, onUseRich: (([Block]) -> Void)?, dismissOnly: Bool, onToneChanged: ((TranslationTone) -> Void)?, translateEntireChat: (() -> Void)?, alwaysUsePeerId: PeerId?, analyticsContext: AnalyticsContext?, useTextSystemForOriginalCollapse: Bool) {
            self.context = context
            self.origin = Analytics.shared.captureContext(engine: context.engine, peerId: messageId?.peerId ?? context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
            self.draft = draft
            self.configState = configState
            self.messageId = messageId
            self.isRichMessage = isRichMessage
            let page = richMessagePage ?? richBlocks.flatMap { richTextInstantPage(from: outgoingBlocks(fromSelection: $0), media: [:]) }
            self.richPage = page
            self.standaloneOriginal = useTextSystemForOriginalCollapse && entities.isEmpty && page == nil
                ? TranslateStandaloneOriginalText(text: text) : nil
            self.onUse = onUse
            self.onSend = onSend
            self.onUseRich = onUseRich
            self.dismissOnly = dismissOnly
            self.onToneChanged = onToneChanged
            self.translateEntireChatCallback = translateEntireChat
            self.alwaysUsePeerId = alwaysUsePeerId
            let inputMode = onUse != nil || onUseRich != nil
            self.isInputMode = inputMode

            let filteredEntities = onUse == nil ? entities : entities.filter { entity in
                if case .FormattedDate = entity.type {
                    return false
                }
                return true
            }

            let initialToLang = inputMode ? (UserDefaults.standard.string(forKey: lastInputTranslateToLangKey) ?? toLang) : toLang
            var initial = TranslateLegacyState(
                text: text,
                textEntities: filteredEntities,
                from: from,
                to: Translate.normalizeLanguageCode(initialToLang),
                fromIsRevealed: !canBreak,
                toIsRevealed: true
            )
            initial.tones = translateConfigStyles(from: context)
            initial.canCopy = messageId == nil
            initial.mode = inputMode ? .style : .translate
            initial.styleId = ""
            self.state = initial

            let input = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: filteredEntities), associatedMedia: [:]))
            var inset = 0
            self.blocks = cut_long_message(text, 1024).compactMap { value in
                let sub = input.subInputState(from: NSMakeRange(inset, value.length))
                inset += value.length
                return (value, sub.messageTextEntities())
            }

            actionsDisposable.add(requestDisposable)
            actionsDisposable.add(promptRequestDisposable)
        }

        deinit {
            actionsDisposable.dispose()
        }

        func capture() -> AnalyticsContext {
            Analytics.shared.captureContext(engine: context.engine, peerId: messageId?.peerId ?? context.peerId, inherited: origin)
        }

        var initialButtonTitle: String {
            if isInputMode { return "Translate.Apply" }
            if dismissOnly { return "Modal.OK" }
            return "Context.Copy"
        }

        func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
            let id = nextSubscriberId
            nextSubscriberId += 1
            subscribers[id] = update
            if !started {
                started = true
                startPipelines()
            }
            update(currentRecord())
            return { [weak self] in
                self?.subscribers[id] = nil
                if self?.subscribers.isEmpty == true {
                    self?.actionsDisposable.dispose()
                }
            }
        }

        private func publish() {
            let value = currentRecord()
            subscribers.values.forEach { $0(value) }
        }

        var standaloneOriginalRegistry: LoomHostText? {
            standaloneOriginal?.registry
        }

        func refreshStandaloneOriginalAppearance() {
            guard standaloneOriginal != nil, !subscribers.isEmpty else { return }
            publish()
        }

        private func currentRecord() -> Value {
            let fromName = TranslateLoomLibrary.originalLanguageName(state.from)
            let original = standaloneOriginal?.layout(fromName: fromName, revealed: state.fromIsRevealed, presentation: theme)
            let fromFits = original?.fitsCollapsed ?? fromFitsCollapsed(width: 292)
            return TranslateLoomLibrary.record(
                state,
                context: context,
                fromName: fromName,
                standaloneOriginal: original,
                isInputMode: isInputMode,
                dismissOnly: dismissOnly,
                hasSend: onSend != nil,
                hasTranslateEntireChat: translateEntireChatCallback != nil,
                isRich: richPage != nil,
                hasAlwaysUse: alwaysUsePeerId != nil && state.alwaysUse != nil,
                fromFitsCollapsed: fromFits,
                translatedRichRevision: translatedRichRevision
            )
        }

        private func fromFitsCollapsed(width: CGFloat) -> Bool {
            if let page = richPage {
                let measured = layoutRich(key: "original", page: page, width: width)
                return measured.fullHeight <= TranslateLoomLibrary.collapsedRichHeight
            }
            let attr = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: state.textEntities)], for: state.text, message: nil, context: context, fontSize: FontSize.text, openInfo: { _, _, _, _ in }, isDark: theme.colors.isDark, bubbled: true).mutableCopy() as! NSMutableAttributedString
            InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: state.textEntities, isPremium: context.isPremium)
            let collapsed = attr.trimNewLinesToSpace
            var blocks: [TextSystem.AttributedParagraphBlock] = []
            collapsed.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: collapsed.length)) { value, range, _ in
                guard let quote = value as? TextViewBlockQuoteData else { return }
                let header = quote.header.map { CGSize(width: $0.0.size.width, height: 20) } ?? .zero
                blocks.append(.init(range: range, padding: quote.space, trailingInset: 20, headerSize: header))
            }
            return !TextSystem.shapeAttributedParagraph(collapsed, width: width, lineLimit: 2, blocks: blocks).truncated
        }

        private func updateState(_ mutate: (inout TranslateLegacyState) -> Void) {
            let presentation = capture().beginPresentation()
            defer { presentation.end() }
            let previous = state
            mutate(&state)
            if state.translatedRich != previous.translatedRich {
                translatedRichRevision += 1
                richLayoutCache = richLayoutCache.filter { $0.key == "original" }
            }
            if state != previous {
                publish()
            }
            if let alwaysUsePeerId, let wasEnabled = previous.alwaysUse, let enabled = state.alwaysUse {
                let settings = enabled ? state.alwaysUseSettings : nil
                if (enabled && settings != nil && (!wasEnabled || previous.alwaysUseSettings != settings)) || (wasEnabled && !enabled) {
                    let req = context.engine.messages.setAiComposeChatStyle(peerId: alwaysUsePeerId, style: settings?.cloudStyle)
                    _ = (req |> deliverOnMainQueue).startStandalone(error: { [weak self] _ in
                        guard let self else { return }
                        guard self.state.alwaysUse == enabled, !enabled || self.state.alwaysUseSettings == settings else { return }
                        self.state.alwaysUse = wasEnabled
                        self.publish()
                        _ = self.activeView?.handle("alwaysUseFailed")
                    }, completed: { [weak self] in
                        guard let self else { return }
                        ChatAIEditorSettings.save(nil, postbox: self.context.account.postbox, peerId: alwaysUsePeerId)
                    })
                }
            }
        }

        private func triggerReloadStyles() {
            let presentation = capture().beginPresentation()
            defer { presentation.end() }
            reloadStyles.set(reloadCounter.modify { $0 + 1 })
        }

        private func startPipelines() {
            let presentation = capture().beginPresentation()
            defer { presentation.end() }

            if let messageId {
                let copyRestriction = context.account.postbox.transaction { transaction -> String? in
                    var isProtected = true
                    if let message = transaction.getMessage(messageId) {
                        isProtected = message.containsSecretMedia || message.isCopyProtected()
                        if !isProtected, let cachedData = transaction.getPeerCachedData(peerId: messageId.peerId) as? CachedUserData {
                            isProtected = cachedData.flags.contains(.copyProtectionEnabled) || cachedData.flags.contains(.myCopyProtectionEnabled)
                        }
                    }
                    if !isProtected {
                        return nil
                    }
                    return transaction.getPeer(messageId.peerId).map(protectedCopyText) ?? L.copyRestricted.chat
                }
                actionsDisposable.add((copyRestriction |> deliverOnMainQueue).start(next: { [weak self] copyRestriction in
                    self?.updateState { current in
                        current.canCopy = copyRestriction == nil
                        current.copyRestriction = copyRestriction
                    }
                }))
            }

            let cloudStylesSignal: Signal<[TranslationStyleItem], NoError> = reloadStyles.get()
            |> mapToSignal { [weak self] _ -> Signal<[TelegramComposeAIMessageMode.CloudStyle], NoError> in
                guard let self else { return .complete() }
                let presentation = self.capture().beginPresentation()
                defer { presentation.end() }
                return self.context.engine.messages.composeAIMessageStyles()
            }
            |> map { [weak self] cloudStyles -> [TranslationStyleItem] in
                let presentation = self?.capture().beginPresentation()
                defer { presentation?.end() }
                return cloudStyles.map { makeTranslateStyleItem(from: $0) }
            }

            actionsDisposable.add(capture().preservingPresentation(cloudStylesSignal |> deliverOnMainQueue).start(next: { [weak self] styles in
                guard let self else { return }
                var reordered = styles
                let pinned = self.pinnedNewStyleIds.with { $0 }
                if !pinned.isEmpty {
                    var remaining = reordered
                    var front: [TranslationStyleItem] = []
                    for id in pinned {
                        let target = "custom_\(id)"
                        if let idx = remaining.firstIndex(where: { $0.id == target }) {
                            front.append(remaining.remove(at: idx))
                        }
                    }
                    reordered = front + remaining
                }
                let authorIds = Array(Set(reordered.compactMap { $0.authorId }))
                self.updateState { current in
                    current.styles = reordered
                    if case let .slug(slug) = current.restoredStyle, let item = reordered.first(where: { $0.slug == slug }) {
                        current.styleId = item.id
                    }
                }
                if !authorIds.isEmpty {
                    let authorsSignal = self.context.engine.data.get(EngineDataMap(authorIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
                    self.actionsDisposable.add(self.capture().preservingPresentation(authorsSignal |> deliverOnMainQueue).start(next: { [weak self] peers in
                        self?.updateState { current in
                            for (id, peer) in peers {
                                if let peer, let addressName = peer.addressName, !addressName.isEmpty {
                                    current.authorNames[id] = addressName
                                }
                            }
                        }
                    }))
                }
            }))

            if let alwaysUsePeerId {
                actionsDisposable.add((ChatAIEditorSettings.observe(engine: context.engine, peerId: alwaysUsePeerId)
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { [weak self] saved in
                        guard let self else { return }
                        self.updateState { current in
                            current.alwaysUse = saved != nil
                            if let saved {
                                current.emojify = saved.emojify
                                switch saved.kind {
                                case .translate:
                                    current.mode = .translate
                                    current.to = saved.language ?? current.to
                                    current.restoredTranslationTone = saved.style
                                    if case let .standard(tone) = saved.style {
                                        current.toneId = tone
                                        current.tone = TranslationTone(rawValue: tone) ?? .neutral
                                    }
                                case .style:
                                    current.mode = .style
                                    current.restoredStyle = saved.style
                                    switch saved.style {
                                    case let .standard(style):
                                        current.styleId = style
                                    case let .custom(id, _):
                                        current.styleId = "custom_\(id)"
                                    case let .slug(slug):
                                        current.styleId = current.styles.first(where: { $0.slug == slug })?.id ?? "slug_\(slug)"
                                    case nil:
                                        break
                                    }
                                case .fix:
                                    current.mode = .fix
                                }
                            }
                        }
                        self.request()
                    }))
            } else {
                request()
            }
        }

        func request() {
            let presentation = capture().beginPresentation()
            defer { presentation.end() }
            let current = state

            if current.limitExceeded {
                return
            }

            let promptIsEmpty = current.styleId == "prompt" && current.customPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if isInputMode && current.mode == .style && (current.styleId.isEmpty || promptIsEmpty) && !current.emojify {
                updateState { s in
                    s.translated = s.text
                    s.translatedEntities = s.textEntities
                    s.translatedRich = nil
                    s.isTranslating = false
                }
                return
            }

            let key = current.cacheKey
            if let cached = current.cache[key] {
                updateState { s in
                    s.translated = cached.text
                    s.translatedEntities = cached.entities
                    s.translatedRich = s.richCache[key]
                    s.isTranslating = false
                }
                return
            }

            updateState { s in
                s.isTranslating = true
            }

            if !isInputMode, isRichMessage, let messageId {
                let richSignal = context.engine.messages.translateRichMessage(messageId: messageId, toLang: current.to, tone: current.tone)
                |> deliverOnMainQueue
                requestDisposable.set(capture().preservingPresentation(richSignal).start(next: { [weak self] page in
                    self?.updateState { s in
                        if let page {
                            let (previewText, previewEntities) = richTextPlainPreview(from: page)
                            s.translated = previewText
                            s.translatedEntities = previewEntities
                            s.translatedRich = page
                            s.cache[key] = TranslateComposeResult(text: previewText, entities: previewEntities)
                            s.richCache[key] = page
                        } else {
                            s.translated = s.text
                            s.translatedEntities = s.textEntities
                        }
                        s.isTranslating = false
                    }
                }, error: { [weak self] error in
                    self?.updateState { s in
                        s.isTranslating = false
                        if case .limitExceeded = error {
                            s.limitExceeded = true
                            s.translated = s.text
                            s.translatedEntities = s.textEntities
                        } else {
                            s.translated = L.unscoped.unknownError
                        }
                    }
                }))
                return
            }

            if isInputMode, let richPage {
                let proofread = current.mode == .fix
                let translateToLang: String? = current.mode == .translate ? current.to : nil
                var changeStyle: TelegramComposeAIMessageMode.CloudStyle.Reference? = nil
                var customPrompt: String? = nil
                if current.mode == .style {
                    if current.styleId == "prompt" {
                        customPrompt = current.customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    } else if !current.styleId.isEmpty {
                        changeStyle = current.selectedStyle
                    }
                } else if current.mode == .translate {
                    changeStyle = current.translationStyle
                }
                let emojify = current.mode == .fix ? false : current.emojify

                let richSignal = context.engine.messages.composeRichMessageWithAI(instantPage: richPage, proofread: proofread, translateToLang: translateToLang, changeStyle: changeStyle, customPrompt: customPrompt, emojify: emojify)
                |> deliverOnMainQueue
                requestDisposable.set(capture().preservingPresentation(richSignal).start(next: { [weak self] page in
                    let (previewText, previewEntities) = richTextPlainPreview(from: page)
                    self?.updateState { s in
                        s.translated = previewText.isEmpty ? s.text : previewText
                        s.translatedEntities = previewEntities
                        s.translatedRich = page
                        s.isTranslating = false
                        s.cache[key] = TranslateComposeResult(text: s.translated ?? previewText, entities: s.translatedEntities)
                        s.richCache[key] = page
                    }
                }, error: { [weak self] error in
                    self?.updateState { s in
                        s.isTranslating = false
                        if case .limitExceeded = error {
                            s.limitExceeded = true
                            s.translated = s.text
                            s.translatedEntities = s.textEntities
                        } else {
                            s.translated = L.unscoped.unknownError
                        }
                    }
                }))
                return
            }

            let signal: Signal<(detect: String?, result: String, entities: [MessageTextEntity]), Translate.Error>
            if isInputMode {
                let proofread = current.mode == .fix
                let translateToLang: String? = current.mode == .translate ? current.to : nil
                let changeStyle: TelegramComposeAIMessageMode.CloudStyle.Reference?
                if current.mode == .style {
                    changeStyle = current.selectedStyle
                } else if current.mode == .translate {
                    changeStyle = current.translationStyle
                } else {
                    changeStyle = nil
                }
                let emojify = current.mode == .fix ? false : current.emojify

                signal = context.engine.messages.composeMessageWithAI(text: current.text, entities: current.textEntities, proofread: proofread, translateToLang: translateToLang, changeStyle: changeStyle, emojify: emojify)
                |> mapError { error -> Translate.Error in
                    if case .limitExceeded = error {
                        return .limitExceeded
                    }
                    return .generic
                }
                |> map { result -> (detect: String?, result: String, entities: [MessageTextEntity]) in
                    return (detect: nil, result: result.0, entities: result.1)
                }
            } else if let messageId {
                signal = context.engine.messages.translate(text: current.text, toLang: current.to, tone: current.tone, messageId: messageId)
                |> mapError { _ -> Translate.Error in
                    return .generic
                }
                |> map { result -> (detect: String?, result: String, entities: [MessageTextEntity]) in
                    if let result {
                        return (detect: nil, result: result.0, entities: result.1)
                    } else {
                        return (detect: nil, result: "", entities: [])
                    }
                }
            } else {
                signal = translateBlocks(context: context, from: current.from, to: current.to, blocks: blocks, configState: configState, tone: current.tone)
            }

            requestDisposable.set(capture().preservingPresentation(signal).start(next: { [weak self] result in
                self?.updateState { s in
                    if result.result.isEmpty {
                        s.translated = s.text
                        s.translatedEntities = s.textEntities
                    } else {
                        s.translated = result.result
                        s.translatedEntities = result.entities
                    }
                    s.isTranslating = false
                    s.cache[key] = TranslateComposeResult(text: s.translated ?? result.result, entities: s.translatedEntities)
                    if s.from == nil {
                        s.from = result.detect
                    }
                }
            }, error: { [weak self] error in
                self?.updateState { s in
                    s.isTranslating = false
                    if case .limitExceeded = error {
                        s.limitExceeded = true
                        s.translated = s.text
                        s.translatedEntities = s.textEntities
                    } else {
                        s.translated = L.unscoped.unknownError
                    }
                }
            }))
        }

        func setMode(_ raw: String) {
            guard let mode = TranslateTabMode(rawValue: raw) else { return }
            updateState { s in s.mode = mode }
            request()
        }

        func setFrom(_ code: String?) {
            updateState { s in s.from = code?.isEmpty == true ? nil : code }
            request()
        }

        func setTo(_ code: String) {
            if isInputMode {
                UserDefaults.standard.set(code, forKey: lastInputTranslateToLangKey)
            }
            updateState { s in s.to = code }
            request()
        }

        func setTone(_ toneId: String) {
            let tone = TranslationTone(rawValue: toneId) ?? .neutral
            updateState { s in
                s.toneId = toneId
                s.restoredTranslationTone = nil
                s.tone = tone
            }
            request()
            let presentation = capture().beginPresentation()
            defer { presentation.end() }
            onToneChanged?(tone)
        }

        func setStyle(_ styleId: String) {
            updateState { s in
                s.styleId = styleId
                s.restoredStyle = nil
            }
            request()
        }

        func toggleEmojify() {
            updateState { s in s.emojify = !s.emojify }
            request()
        }

        func setCustomPrompt(_ prompt: String) {
            guard state.customPrompt != prompt else { return }
            updateState { s in s.customPrompt = prompt }
            promptRequestDisposable.set(capture().preservingPresentation(Signal<Void, NoError>.single(Void()) |> delay(1.0, queue: .mainQueue())).start(completed: { [weak self] in
                self?.request()
            }))
        }

        func revealFrom() {
            updateState { s in s.fromIsRevealed = true }
        }

        func copyTranslation() {
            let presentation = capture().beginPresentation()
            defer { presentation.end() }
            if let text = state.translatedAttr(context: context) {
                _ = LinkHooks.shared.globalLinkExecutor().copyAttributedString(text)
            }
        }

        func translateEntireChat() {
            let presentation = capture().beginPresentation()
            defer { presentation.end() }
            translateEntireChatCallback?()
        }

        func toggleAlwaysUse() {
            updateState { s in
                if let enabled = s.alwaysUse, s.canToggleAlwaysUse {
                    s.alwaysUse = !enabled
                }
            }
        }

        private func appliedText() -> NSAttributedString? {
            if let draft, state.translated == state.text, state.translatedEntities == state.textEntities {
                return draft.attributedString()
            }
            return state.translatedAttr(context: context)
        }

        func apply(send: Bool) {
            let analyticsContext = capture()
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            if send {
                if let text = appliedText() {
                    onSend?(analyticsContext.isExcluded || analyticsContext.scope?.isValid != true ? chatInputTextExcludingAnalytics(text) : text)
                }
                return
            }
            if let onUseRich {
                if let rich = state.translatedRich {
                    let (blocks, _) = richTextOutgoing(from: rich)
                    onUseRich(coreBlocks(fromOutgoing: blocks))
                }
                return
            }
            if let text = appliedText(), let onUse {
                onUse(analyticsContext.isExcluded || analyticsContext.scope?.isValid != true ? chatInputTextExcludingAnalytics(text) : text)
            }
        }

        func openAboutCocoon() {
            let analyticsContext = capture()
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            TranslateAppActions.showAboutCocoonModal(context, analyticsContext: analyticsContext)
        }

        func openPremium() {
            let analyticsContext = capture()
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            FeatureNavigationAppActions.showPremiumBoardingObserved(context, context.window, .aiCompose, false, nil, analyticsContext: analyticsContext)
        }

        func createStyle() {
            let analyticsContext = capture()
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            if let modal = AIStyleModalController(context: context, onCompleted: { [weak self] newStyleId in
                guard let self else { return }
                if let newStyleId {
                    _ = self.pinnedNewStyleIds.modify { [newStyleId] + $0.filter { $0 != newStyleId } }
                }
                self.triggerReloadStyles()
            }, analyticsContext: analyticsContext) {
                showModal(with: modal, for: context.window)
            }
        }

        func editStyle(_ styleId: String) {
            guard let style = state.styles.first(where: { $0.id == styleId }), style.isAuthor, let cloudStyle = style.cloudStyle else { return }
            let analyticsContext = capture()
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            if let modal = AIStyleModalController(context: context, editing: cloudStyle, onCompleted: { [weak self] _ in
                self?.triggerReloadStyles()
            }, analyticsContext: analyticsContext) {
                showModal(with: modal, for: context.window)
            }
        }

        func shareStyle(_ styleId: String) {
            guard let style = state.styles.first(where: { $0.id == styleId }), let slug = style.slug else { return }
            let analyticsContext = capture()
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            TranslateAppActions.shareLink(context, context.meUrlPrefix + "addstyle/\(slug)", analyticsContext: analyticsContext)
        }

        func deleteStyle(_ styleId: String, forAll: Bool) {
            guard let style = state.styles.first(where: { $0.id == styleId }), case let .custom(id, accessHash) = style.reference else { return }
            let analyticsContext = capture()
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            if forAll && style.isAuthor {
                _ = analyticsContext.preservingPresentation(context.engine.messages.deleteAITextStyle(id: id, accessHash: accessHash)).startStandalone()
            } else {
                _ = analyticsContext.preservingPresentation(context.engine.messages.unsaveAITextStyle(id: id, accessHash: accessHash)).startStandalone()
            }
            updateState { s in
                s.styles.removeAll(where: { $0.id == styleId })
                if s.styleId == styleId {
                    s.styleId = ""
                }
            }
            request()
        }

        func showStyleTooltip(anchorId: String, text: String, call: LoomCall) {
            guard let view = call.origin as? LoomView else { return }
            delay(0.2, closure: { [weak view] in
                guard let view, let element = view.element(id: anchorId) else { return }
                let rect = view.rect(of: element)
                guard rect.width > 0, rect.height > 0 else { return }
                LoomPlainTooltip.present(for: view, text: text, rect: rect)
            })
        }

        func showLimitNotice() {
            delay(0.2, closure: { [weak self] in
                guard let self else { return }
                let presentation = self.capture().beginPresentation()
                defer { presentation.end() }
                showModalText(for: self.context.window, text: L.translate.dailyLimitInfo, title: L.translate.dailyLimitReached)
            })
        }

        func richPage(for key: String) -> (page: InstantPage, revealed: Bool, canCopy: Bool)? {
            if key == "original", let richPage {
                return (richPage, state.fromIsRevealed, state.canCopy)
            }
            if key.hasPrefix("translated_"), let translatedRich = state.translatedRich {
                return (translatedRich, state.toIsRevealed, state.canCopy)
            }
            return nil
        }

        func layoutRich(key: String, page: InstantPage, width: CGFloat) -> (layout: InstantPageV2Layout, theme: InstantPageTheme, fullHeight: CGFloat, collapsedHeight: CGFloat) {
            let available = max(40, width)
            let themeKey = ObjectIdentifier(theme)
            if let cached = richLayoutCache[key], cached.width == available, cached.theme == themeKey {
                return (cached.layout, cached.pageTheme, cached.fullHeight, cached.collapsedHeight)
            }
            let webpage = TelegramMediaWebpage(
                webpageId: MediaId(namespace: 0, id: 0),
                content: .Loaded(TelegramMediaWebpageLoadedContent(
                    url: "", displayUrl: "", hash: 0, type: nil,
                    websiteName: nil, title: nil, text: nil,
                    embedUrl: nil, embedType: nil, embedSize: nil, duration: nil,
                    author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
                    image: nil, file: nil, story: nil, attributes: [],
                    instantPage: page
                ))
            )
            let ipTheme = ChatInstantPageTheme.buildInstantPageTheme(for: theme, isIncoming: true, isBubbled: false)
            let layout = layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: available, horizontalInset: 0, theme: ipTheme)
            let fullHeight = layout.items.map { $0.frame.maxY }.max() ?? layout.contentSize.height
            var snapped: CGFloat = 0
            for item in layout.items {
                if case let .text(textValue) = item {
                    for line in textValue.textItem.lines {
                        let bottom = textValue.frame.minY + line.frame.maxY
                        if bottom <= TranslateLoomLibrary.collapsedRichHeight {
                            snapped = max(snapped, bottom)
                        }
                    }
                } else if item.frame.maxY <= TranslateLoomLibrary.collapsedRichHeight {
                    snapped = max(snapped, item.frame.maxY)
                }
            }
            let collapsed = snapped > 0 ? snapped + 2 : TranslateLoomLibrary.collapsedRichHeight
            richLayoutCache[key] = (available, themeKey, layout, ipTheme, fullHeight, collapsed)
            return (layout, ipTheme, fullHeight, collapsed)
        }
    }

    static func languageMenu(selected: String?) -> Value {
        let languages = Translate.codes
        let normalizedCode = selected.flatMap { $0.isEmpty ? nil : Translate.normalizeLanguageCode($0) }
        let selectedIndex = normalizedCode.flatMap { code in
            languages.firstIndex { $0.code.contains(code) }
        }
        var items: [Value] = languages.enumerated().map { index, language in
            let code = language.code[0]
            let title = "\(translateFlagEmoji(for: code)) \(language.language)"
            return .record([
                "title": .string(title),
                "id": .string(code),
                "checked": .bool(index == selectedIndex),
            ])
        }
        if let selectedIndex, selectedIndex != items.startIndex {
            let chosen = items.remove(at: selectedIndex)
            items.insert(chosen, at: 0)
        }
        return .list(items)
    }

    static func spans(_ text: String, entities: [MessageTextEntity], trimNewlines: Bool) -> Value {
        guard !text.isEmpty else { return .list([]) }
        let source = trimNewlines ? text.replacingOccurrences(of: "\n", with: " ") : text
        let ns = source as NSString
        var cuts: Set<Int> = [0, ns.length]
        var marks: [(range: Range<Int>, attrs: [(String, Value)])] = []
        for entity in entities {
            let range = max(0, entity.range.lowerBound) ..< min(ns.length, entity.range.upperBound)
            guard !range.isEmpty else { continue }
            var attrs: [(String, Value)] = []
            switch entity.type {
            case .Bold:
                attrs.append(("weight", .string("bold")))
            case .Italic:
                attrs.append(("italic", .bool(true)))
            case .Strikethrough:
                attrs.append(("strike", .bool(true)))
            case .Underline:
                attrs.append(("underline", .bool(true)))
            case .Code:
                attrs.append(("mono", .bool(true)))
                attrs.append(("color", .string("link")))
            case .Pre:
                attrs.append(("mono", .bool(true)))
            case .Spoiler:
                attrs.append(("spoiler", .bool(true)))
            case let .CustomEmoji(_, fileId):
                attrs.append(("emoji", .string("\(fileId)")))
            case .Url, .Email, .TextUrl, .Mention, .TextMention, .BotCommand, .Hashtag, .BankCard, .PhoneNumber, .TonAddress:
                attrs.append(("color", .string("link")))
            default:
                continue
            }
            guard !attrs.isEmpty else { continue }
            marks.append((range, attrs))
            cuts.insert(range.lowerBound)
            cuts.insert(range.upperBound)
        }
        let points = cuts.sorted()
        var out: [Value] = []
        for (from, to) in zip(points, points.dropFirst()) where to > from {
            var span: [String: Value] = ["text": .string(ns.substring(with: NSRange(location: from, length: to - from)))]
            for mark in marks where mark.range.lowerBound <= from && to <= mark.range.upperBound {
                for (key, value) in mark.attrs {
                    span[key] = value
                }
            }
            out.append(.record(span))
        }
        return .list(Array(out.prefix(LoomSpans.maxSpans)))
    }

    private static func originalLanguageName(_ language: String?) -> String {
        if let language, let value = Translate.find(language) {
            return _NSLocalizedString(value.localizationKey)
        }
        return L.translate.languageAuto
    }

    private static func record(_ state: TranslateLegacyState, context: any AccountContextProtocol, fromName: String, standaloneOriginal: TranslateStandaloneOriginalText.Layout?, isInputMode: Bool, dismissOnly: Bool, hasSend: Bool, hasTranslateEntireChat: Bool, isRich: Bool, hasAlwaysUse: Bool, fromFitsCollapsed: Bool, translatedRichRevision: Int) -> Value {
        let toName: String
        if let value = Translate.find(state.to) {
            toName = _NSLocalizedString(value.localizationKey)
        } else {
            toName = L.translate.languageAuto
        }

        let tones = state.tones
        let toneName: String
        switch state.translationStyle {
        case let .custom(id, _):
            toneName = state.styles.first(where: { $0.id == "custom_\(id)" })?.title ?? L.translate.modalControllerSavedStyle
        case let .slug(slug):
            toneName = state.styles.first(where: { $0.slug == slug })?.title ?? L.translate.modalControllerSavedStyle
        case .standard, nil:
            toneName = tones.first(where: { $0.id == state.toneId })?.title ?? tones.first?.title ?? "Neutral"
        }

        var activeStyles: [TranslationStyleItem] = !state.styles.isEmpty ? state.styles : translateConfigStyles(from: context)
        if isRich {
            activeStyles.insert(TranslationStyleItem(id: "prompt", title: L.translateModal.promptStyle, fileId: 0), at: 0)
        }

        let selectedAuthor: String
        if isInputMode && state.mode == .style,
           let selected = activeStyles.first(where: { $0.id == state.styleId }),
           let authorId = selected.authorId,
           let addressName = state.authorNames[authorId], !addressName.isEmpty {
            selectedAuthor = addressName
        } else {
            selectedAuthor = ""
        }

        let isLoading = state.translated == nil || state.isTranslating
        let showPreviousWhileLoading = state.isTranslating && state.translated != nil
        let loadingText = showPreviousWhileLoading ? (state.translated ?? "") : state.text
        let loadingEntities = showPreviousWhileLoading ? state.translatedEntities : state.textEntities

        let styleValues: [Value] = activeStyles.map { style in
            let author = style.authorId.flatMap { state.authorNames[$0] } ?? ""
            return .record([
                "id": .string(style.id),
                "title": .string(style.title),
                "fileId": .string(style.fileId == 0 ? "" : String(style.fileId)),
                "isCustom": .bool(style.isCustom),
                "isAuthor": .bool(style.isAuthor),
                "slug": .string(style.slug ?? ""),
                "authorUsername": .string(author),
            ])
        }

        let toneValues: [Value] = tones.map { tone in
            .record([
                "id": .string(tone.id),
                "title": .string(tone.title),
            ])
        }

        let fromHeaderSpans: Value = standaloneOriginal?.headerSpans ?? .null
        let fromBodySpans: Value = standaloneOriginal?.bodySpans ?? .null
        let fromMoreSpans: Value = standaloneOriginal?.moreSpans ?? .null
        let fromBodyWidth: Value = standaloneOriginal.map { original -> Value in .double(Double(original.bodyWidth)) } ?? .null
        let fromHeaderHeight: Double = Double(standaloneOriginal?.headerHeight ?? 16)
        let fromMoreHeight: Double = Double(standaloneOriginal?.moreHeight ?? 18)
        let fromSpans: Value = spans(state.text, entities: state.textEntities, trimNewlines: !state.fromIsRevealed)
        let translatedSpans: Value = spans(state.translated ?? "", entities: state.translatedEntities, trimNewlines: !state.toIsRevealed)
        let translatedRichKey: String = !isLoading && state.translatedRich != nil ? "translated_\(translatedRichRevision)" : ""
        let loadingSpans: Value = isLoading && !loadingText.isEmpty ? spans(loadingText, entities: loadingEntities, trimNewlines: true) : .list([])
        return .record([
            "ready": .bool(true),
            "isInputMode": .bool(isInputMode),
            "dismissOnly": .bool(dismissOnly),
            "hasSend": .bool(hasSend),
            "hasTranslateEntireChat": .bool(hasTranslateEntireChat),
            "isRich": .bool(isRich),
            "mode": .string(state.mode.rawValue),
            "copyRestriction": .string(state.copyRestriction ?? ""),
            "canCopy": .bool(state.canCopy),
            "fromCode": .string(state.from ?? ""),
            "fromName": .string(fromName),
            "fromHeaderSpans": fromHeaderSpans,
            "fromBodySpans": fromBodySpans,
            "fromMoreSpans": fromMoreSpans,
            "fromBodyWidth": fromBodyWidth,
            "fromHeaderHeight": .double(fromHeaderHeight),
            "fromMoreHeight": .double(fromMoreHeight),
            "fromSpans": fromSpans,
            "fromRichKey": .string(isRich ? "original" : ""),
            "fromRevealed": .bool(state.fromIsRevealed),
            "fromCanReveal": .bool(!state.fromIsRevealed && !fromFitsCollapsed),
            "toCode": .string(state.to),
            "toName": .string(toName),
            "toneId": .string(state.toneId),
            "isDefaultTone": .bool(state.translationStyle == nil),
            "toneName": .string(toneName),
            "tones": .list(toneValues),
            "styles": .list(styleValues),
            "styleId": .string(state.styleId),
            "selectedAuthor": .string(selectedAuthor),
            "customPrompt": .string(state.customPrompt),
            "emojify": .bool(state.emojify),
            "limitExceeded": .bool(state.limitExceeded),
            "isTranslating": .bool(state.isTranslating),
            "hasTranslated": .bool(state.translated != nil),
            "translatedSpans": translatedSpans,
            "translatedRichKey": .string(translatedRichKey),
            "loadingSpans": loadingSpans,
            "hasAlwaysUse": .bool(hasAlwaysUse),
            "alwaysUse": .bool(state.alwaysUse == true),
            "canToggleAlwaysUse": .bool(state.canToggleAlwaysUse),
        ])
    }

    private static func richKey(_ element: Element) -> String? {
        let name = element.style.image
        guard name.hasPrefix(richPrefix) else { return nil }
        return String(name.dropFirst(richPrefix.count))
    }

    static func configureModal(_ screen: LoomScreenController, interactions baseInteractions: ModalInteractions?, size: NSSize, hasSend: Bool, origin: AnalyticsContext?, refreshStandaloneOriginal: @escaping () -> Void) -> LoomModalController {
        let interactions: ModalInteractions?
        if hasSend, let base = baseInteractions {
            interactions = ModalInteractions(
                acceptTitle: base.acceptTitle,
                accept: { [weak screen] in screen?.handle("primary") },
                height: base.height,
                singleButton: true,
                extraActionImage: theme.icons.send_message_large,
                extraAction: { [weak screen] in screen?.handle("extraAction") }
            )
        } else {
            interactions = baseInteractions
        }
        let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
        if let origin {
            screen.analyticsContext = origin
            modal.analyticsContext = origin
        }
        let syncButton: (Value?) -> Void = { [weak interactions] value in
            guard let interactions, case let .record(r)? = value else { return }
            let enabled = r["enabled"]?.isTruthy ?? true
            let hasImage = !(r["image"]?.asString ?? "").isEmpty
            interactions.updateExtraAction { button in
                button.isEnabled = enabled
            }
            interactions.updateDone { button in
                button.direction = hasImage ? .right : .left
            }
        }
        screen.observe("button") { value in
            syncButton(value)
        }
        modal.onAppear = { [weak screen] _ in
            syncButton(screen?.loomView?.runtime.value(of: "button"))
            refreshStandaloneOriginal()
        }
        return modal
    }

    static func make(context: any AccountContextProtocol, from: String?, toLang: String, text: String, entities: [MessageTextEntity], draft: ChatTextInputState?, canBreak: Bool, configState: AppConfigTranslateState, messageId: MessageId?, isRichMessage: Bool, richMessagePage: InstantPage?, onUse: ((NSAttributedString) -> Void)?, onSend: ((NSAttributedString) -> Void)?, richBlocks: [Block]?, onUseRich: (([Block]) -> Void)?, dismissOnly: Bool, onToneChanged: ((TranslationTone) -> Void)?, translateEntireChat: (() -> Void)?, alwaysUsePeerId: PeerId?, analyticsContext: AnalyticsContext?, useTextSystemForOriginalCollapse: Bool) -> Screen {
        let session = Session(
            context: context,
            from: from,
            toLang: toLang,
            text: text,
            entities: entities,
            draft: draft,
            canBreak: canBreak,
            configState: configState,
            messageId: messageId,
            isRichMessage: isRichMessage,
            richMessagePage: richMessagePage,
            onUse: onUse,
            onSend: onSend,
            richBlocks: richBlocks,
            onUseRich: onUseRich,
            dismissOnly: dismissOnly,
            onToneChanged: onToneChanged,
            translateEntireChat: translateEntireChat,
            alwaysUsePeerId: alwaysUsePeerId,
            analyticsContext: analyticsContext,
            useTextSystemForOriginalCollapse: useTextSystemForOriginalCollapse
        )

        let libraries = LoomLibraries([LoomTelegramLibraries.translate])
        libraries.implementSource("translate.state") { _, call, update in
            session.activeView = call.origin as? LoomView
            return session.subscribe(update)
        }
        libraries.implement("translate.languageMenu") { args in
            languageMenu(selected: args.first?.asString)
        }
        libraries.implementAction("translate.setMode") { args, _ in
            if let mode = args.first?.asString { session.setMode(mode) }
        }
        libraries.implementAction("translate.setFrom") { args, _ in
            session.setFrom(args.first?.asString)
        }
        libraries.implementAction("translate.setTo") { args, _ in
            if let code = args.first?.asString { session.setTo(code) }
        }
        libraries.implementAction("translate.setTone") { args, _ in
            if let toneId = args.first?.asString { session.setTone(toneId) }
        }
        libraries.implementAction("translate.setStyle") { args, _ in
            if let styleId = args.first?.asString { session.setStyle(styleId) }
        }
        libraries.implementAction("translate.toggleEmojify") { _, _ in
            session.toggleEmojify()
        }
        libraries.implementAction("translate.setCustomPrompt") { args, _ in
            if let prompt = args.first?.asString { session.setCustomPrompt(prompt) }
        }
        libraries.implementAction("translate.revealFrom") { _, _ in
            session.revealFrom()
        }
        libraries.implementAction("translate.copyTranslation") { _, _ in
            session.copyTranslation()
        }
        libraries.implementAction("translate.translateEntireChat") { _, _ in
            session.translateEntireChat()
        }
        libraries.implementAction("translate.toggleAlwaysUse") { _, _ in
            session.toggleAlwaysUse()
        }
        libraries.implementAction("translate.apply") { args, _ in
            session.apply(send: args.first?.isTruthy == true)
        }
        libraries.implementAction("translate.openAboutCocoon") { _, _ in
            session.openAboutCocoon()
        }
        libraries.implementAction("translate.openPremium") { _, _ in
            session.openPremium()
        }
        libraries.implementAction("translate.createStyle") { _, _ in
            session.createStyle()
        }
        libraries.implementAction("translate.editStyle") { args, _ in
            if let id = args.first?.asString { session.editStyle(id) }
        }
        libraries.implementAction("translate.shareStyle") { args, _ in
            if let id = args.first?.asString { session.shareStyle(id) }
        }
        libraries.implementAction("translate.deleteStyle") { args, _ in
            guard args.count >= 2, let id = args[0].asString else { return }
            session.deleteStyle(id, forAll: args[1].isTruthy)
        }
        libraries.implementAction("translate.showStyleTooltip") { args, call in
            guard args.count >= 2 else { return }
            session.showStyleTooltip(anchorId: args[0].text, text: args[1].text, call: call)
        }
        libraries.implementAction("translate.showLimitNotice") { _, _ in
            session.showLimitNotice()
        }

        let initialState: [String: Value] = [
            "usesStandaloneOriginalReveal": .bool(session.standaloneOriginalRegistry != nil),
            "titleKey": .string(session.isInputMode ? "Translate.AIEditor" : "Translate.Title"),
            "rightBar": .record(["image": .string("icon.chatActionInfo"), "label": .string("VoiceOver.Common.Info"), "hidden": .bool(!session.isInputMode)]),
            "button": .record(["title": .string(session.initialButtonTitle), "enabled": .bool(false), "image": .string(""), "imageInset": .int(0)]),
        ]

        return Screen(
            libraries: libraries,
            state: initialState,
            hostTextRegistry: session.standaloneOriginalRegistry,
            meta: ["analytics": .string(session.isInputMode ? "chat.ai_editor" : "chat.translation")],
            title: session.isInputMode ? L.translate.aiEditor : L.translate.title,
            media: { element, _ in
                guard let key = richKey(element) else { return nil }
                return TranslateRichPreviewControl(session: session, key: key)
            },
            mediaMeasure: { element, width in
                guard let key = richKey(element), let info = session.richPage(for: key) else { return nil }
                let measured = session.layoutRich(key: key, page: info.page, width: width)
                let height = info.revealed ? measured.fullHeight : min(measured.fullHeight, measured.collapsedHeight)
                return CGSize(width: width, height: ceil(height))
            },
            modal: { screen, interactions, size in
                configureModal(screen, interactions: interactions, size: size, hasSend: session.isInputMode && onSend != nil, origin: session.origin, refreshStandaloneOriginal: { [weak session] in
                    session?.refreshStandaloneOriginalAppearance()
                })
            }
        )
    }
}

private final class TranslateRichPreviewControl: LoomNativeControl {
    private let container: TranslateRichPreviewView

    var view: NSView { container }

    init(session: TranslateLoomLibrary.Session, key: String) {
        container = TranslateRichPreviewView(session: session, key: key)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        container.needsLayout = true
    }
}

private final class TranslateRichPreviewView: View {
    private let session: TranslateLoomLibrary.Session
    private let key: String
    private let rich = InstantPageV2View(frame: .zero)
    private var applied: (width: CGFloat, theme: ObjectIdentifier)?

    init(session: TranslateLoomLibrary.Session, key: String) {
        self.session = session
        self.key = key
        super.init(frame: .zero)
        layer?.masksToBounds = true
        rich.layer?.masksToBounds = true
        rich.context = session.context
        addSubview(rich)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        guard frame.width > 0, let info = session.richPage(for: key) else { return }
        let measured = session.layoutRich(key: key, page: info.page, width: frame.width)
        let currentKey = (width: frame.width, theme: ObjectIdentifier(theme))
        rich.canCopy = info.canCopy
        if applied?.width != currentKey.width || applied?.theme != currentKey.theme {
            applied = currentKey
            rich.update(layout: measured.layout, theme: measured.theme)
        }
        let displayHeight = info.revealed ? measured.fullHeight : min(measured.fullHeight, measured.collapsedHeight)
        rich.frame = NSMakeRect(0, 0, max(40, frame.width), displayHeight)
    }
}
