import FeatureNavigation; import PlatformServices
import AppAnalytics
import ChatCore
import ChatInputPanel
import ChatMessageContent
import Foundation
import InAppSettings
import InputDataUI
import InputView
import InstantPageRendering
import LoomCore
import LoomTelegramAPI
import LoomUI
import FoundationUtils
import OnDeviceSpeech
import Postbox
import RichTextEditorCore
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private func richKey(_ element: Element) -> String? {
    guard element.style.image.hasPrefix("translate.rich:") else { return nil }
    let key = String(element.style.image.dropFirst("translate.rich:".count))
    return key == "original" || key.hasPrefix("translated_") ? key : nil
}

private func inputState(_ text: String, _ entities: [MessageTextEntity]) -> ChatTextInputState {
    let end = text.utf16.count
    return ChatTextInputState(inputText: text, selectionRange: end ..< end, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities)))
}

final class TranslateHost: LoomTranslateHost, LoomBoundLibrary {
    let context: any AccountContextProtocol, origin: AnalyticsContext
    let translateInputMode, translateIsRichMessage: Bool
    let translateConfigMode = "enabled", translateText: String
    let translateEntities: [Any], translateBlocks: [(String, [Any])]
    let translateMessageId: (peerId: Int64, namespace: Int32, id: Int32)?, translateAlwaysUsePeerId: Int64?, translateRichPage: Any?
    private let draft: ChatTextInputState?, onUse: ((ChatTextInputState) -> Void)?, onSend: ((ChatTextInputState) -> Void)?
    private let onUseRich: (([Block]) -> Void)?, onToneChanged: ((TranslationTone) -> Void)?, entireChat: (() -> Void)?
    private var translatedPage: InstantPage? { didSet { if oldValue != translatedPage { richLayoutCache = richLayoutCache.filter { $0.key == "original" } } } }
    private var collapsedHeight: CGFloat = 0, minimumWidth: CGFloat = 0, canCopy: Bool
    private let state: [String: Value]
    private var richLayoutCache: [String: (width: CGFloat, theme: ObjectIdentifier, layout: TranslateRichLayout)] = [:]

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let text = arguments.state["text"]?.asString, let toLang = arguments.state["toLang"]?.asString else { return nil }
        let entities: [MessageTextEntity] = arguments.native("entities") ?? [], messageId: MessageId? = arguments.native("messageId"), alwaysUsePeerId: PeerId? = arguments.native("alwaysUsePeerId")
        let page: InstantPage? = arguments.native("richMessagePage") ?? arguments.native("richBlocks").flatMap { richTextInstantPage(from: outgoingBlocks(fromSelection: $0), media: [:]) }
        (self.context, origin) = (context, TranslateAnalytics.capture(context, peerId: messageId?.peerId, inherited: arguments.native("analyticsContext")))
        (draft, onUse, onSend, onUseRich) = (arguments.native("draft"), arguments.native("onUse"), arguments.native("onSend"), arguments.native("onUseRich"))
        (onToneChanged, entireChat) = (arguments.native("onToneChanged"), arguments.native("translateEntireChat"))
        let filtered = onUse == nil ? entities : entities.filter { if case .FormattedDate = $0.type { return false }; return true }
        (translateInputMode, translateIsRichMessage, translateText, translateRichPage, canCopy, translateEntities) = (onUse != nil || onUseRich != nil, arguments.state["rich"]?.isTruthy == true, text, page, messageId == nil, filtered)
        let input = inputState(text, filtered); var inset = 0
        translateBlocks = cut_long_message(text, 1024).map { value in defer { inset += value.length }; return (value, input.subInputState(from: NSMakeRange(inset, value.length)).messageTextEntities()) }
        translateMessageId = messageId.map { ($0.peerId.toInt64(), $0.namespace, $0.id) }
        translateAlwaysUsePeerId = alwaysUsePeerId?.toInt64()
        let language = translateInputMode ? UserDefaults.settings.string(forKey: "translate_input_last_to_lang") ?? toLang : toLang
        state = ["seed": [
            "isInputMode": .bool(translateInputMode), "dismissOnly": arguments.state["dismissOnly"] ?? false, "hasSend": .bool(onSend != nil),
            "hasTranslateEntireChat": .bool(entireChat != nil), "isRich": .bool(page != nil), "canCopy": .bool(messageId == nil),
            "fromCode": arguments.state["from"] ?? "", "toCode": .string(Translate.normalizeLanguageCode(language)), "text": .string(text),
            "entities": LoomInputRichText.displayRecords(filtered), "fromRevealed": arguments.state["fromRevealed"] ?? false,
            "linkPrefix": .string(context.meUrlPrefix), "restoreSettings": .bool(alwaysUsePeerId != nil),
        ], "usesStandaloneOriginalReveal": .bool(arguments.state["standalone"]?.isTruthy == true && entities.isEmpty && page == nil)]
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(state) { $1 }
        screen.meta["analytics"] = translateInputMode ? "chat.ai_editor" : "chat.translation"
        screen.media = { [weak self] element, _ in
            guard let self, richKey(element) != nil, let surface = ArticlePreview() else { return nil }
            surface.view.layer?.masksToBounds = true
            surface.context = context
            return TranslateRichPreviewControl(host: self, surface: surface)
        }
        screen.mediaMeasure = { [weak self] element, width in self?.richPreview(element, width: width).map { CGSize(width: width, height: ceil($0.height)) } }
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("translate.host") { self }
        origin.apply(to: screen)
    }

    func translatePrepare(width: Double, collapsed: Double, minimum: Double) -> Double? {
        (collapsedHeight, minimumWidth) = (CGFloat(collapsed), CGFloat(minimum))
        return (translateRichPage as? InstantPage).map { Double(layoutRich(key: "original", page: $0, width: CGFloat(width)).fullHeight) }
    }
    func translateSetPage(_ page: Any?) { translatedPage = page as? InstantPage }
    func translateDisplayEntities(_ entities: [Any]) -> Value { LoomInputRichText.displayRecords(entities.compactMap { $0 as? MessageTextEntity }) }
    func translatePlainPreview(_ page: Any) -> (String, [Any]) { (page as? InstantPage).map { richTextPlainPreview(from: $0) } ?? ("", []) }
    func translateObserveSettings(_ update: @escaping (String, String?, Bool, Any?, Value) -> Void) -> () -> Void {
        guard let id = translateAlwaysUsePeerId.map(PeerId.init) else { return {} }
        return (ChatAIEditorSettings.observe(engine: context.engine, peerId: id) |> take(1) |> deliverOnMainQueue).start(next: { s in
            let kind = switch s?.kind { case .style: "style"; case .translate: "translate"; case .fix: "fix"; case nil: "" }
            let record: Value = switch s?.style {
            case let .standard(n): ["kind": "standard", "id": .string(n)]
            case let .custom(i, _): ["kind": "custom", "id": .string("custom_\(i)")]
            case let .slug(sl): ["kind": "slug", "slug": .string(sl)]
            case nil: .null
            }
            update(kind, s?.language, s?.emojify == true, s?.style, record)
        }).dispose
    }
    func translateClearSettings() { if let id = translateAlwaysUsePeerId.map(PeerId.init) { ChatAIEditorSettings.save(nil, postbox: context.account.postbox, peerId: id) } }
    func translateCloudStyle(mode: String, language: String, emojify: Bool, ref: Any?) -> Any? {
        let r = ref as? TelegramComposeAIMessageMode.CloudStyle.Reference
        let s: ChatAIEditorSettings? = switch mode {
        case "translate": .init(kind: .translate, language: language, emojify: emojify, style: r)
        case "style": .init(kind: .style, emojify: emojify, style: r)
        case "fix": .init(kind: .fix)
        default: nil
        }
        return s?.cloudStyle
    }
    func translateAlternative(text: String, from: String?, to: String, done: @escaping (String?, String?) -> Void) -> () -> Void {
        Translate.translateText(text: text, from: from, to: to).start(next: { done($0.detect, $0.result) }, error: { _ in done(nil, nil) }).dispose
    }
    func translateCopy(text: String, entities: [Any]) { origin.withPresentation { _ = copyRichTextToClipboard(inputState(text, entities.compactMap { $0 as? MessageTextEntity })) } }
    func translateApply(send: Bool, text: String, entities: [Any], page: Any?) {
        let marks = entities.compactMap { $0 as? MessageTextEntity }, original = translateEntities.compactMap { $0 as? MessageTextEntity }
        TranslateAnalytics.withPresentation(context, peerId: translateMessageId.map { PeerId($0.peerId) }, inherited: origin) { current in
            if !send, let onUseRich { if let page = page as? InstantPage { onUseRich(coreBlocks(fromOutgoing: richTextOutgoing(from: page).blocks)) } } else {
                let result = text == translateText && marks == original ? draft ?? inputState(text, marks) : inputState(text, marks)
                (send ? onSend : onUse)?(current.isExcluded || current.scope?.isValid != true ? result.excludingAnalytics : result)
            }
        }
    }
    func translateTone(_ tone: String) { origin.withPresentation { onToneChanged?(TranslationTone(rawValue: tone) ?? .neutral) } }
    func translateEntireChat() { origin.withPresentation { entireChat?() } }
    func translateOpenCocoon() { context.openFeaturePage("cocoon", analytics: origin) }
    func translateEditStyle(_ style: Any?, done: @escaping (Int64?, Bool) -> Void) {
        origin.withPresentation { [context, origin] in
            var state: [String: Value] = [:]
            if case let .custom(custom)? = (style as? TelegramComposeAIMessageMode.CloudStyle)?.content {
                state = ["styleId": .string(String(custom.id)), "accessHash": .string(String(custom.accessHash)), "name": .string(custom.title), "instructions": .string(custom.prompt ?? ""),
                         "displayAuthor": .bool(custom.authorId != nil), "fileId": .string(custom.emojiFileId.map(String.init) ?? "")]
            }
            state["isEditing"] = .bool(style is TelegramComposeAIMessageMode.CloudStyle)
            LoomScreens.present("ai.style.edit", context: context, state: state, native: ["analyticsContext": TranslateAnalytics.capture(context, inherited: origin)], onResult: { result in
                guard case let .record(fields) = result, fields["saved"] == .bool(true) else { return }
                TranslateAnalytics.withPresentation(context, inherited: origin) { _ in done(fields["id"].flatMap { Int64($0.text) }, fields["deleted"] == .bool(true)) }
            })
        }
    }
    fileprivate func richPreview(_ element: Element, width: CGFloat) -> (layout: TranslateRichLayout, height: CGFloat, canCopy: Bool)? {
        guard let key = richKey(element), let page = key == "original" ? (translateRichPage as? InstantPage) : translatedPage else { return nil }
        let layout = layoutRich(key: key, page: page, width: width)
        return (layout, key == "original" && element.style.maxHeight != nil ? min(layout.fullHeight, layout.collapsedHeight) : layout.fullHeight, canCopy)
    }
    private func layoutRich(key: String, page: InstantPage, width: CGFloat) -> TranslateRichLayout {
        let available = max(minimumWidth, width), themeKey = ObjectIdentifier(theme)
        if let cached = richLayoutCache[key], cached.width == available, cached.theme == themeKey { return cached.layout }
        let layout = TranslateRichLayout(page, width: available, collapsedLimit: collapsedHeight, presentation: theme)
        richLayoutCache[key] = (available, themeKey, layout)
        return layout
    }
}

private final class TranslateRichLayout {
    let layout: InstantPageV2Layout, theme: InstantPageTheme
    let fullHeight: CGFloat, collapsedHeight: CGFloat

    init(_ page: InstantPage, width: CGFloat, collapsedLimit: CGFloat, presentation: TelegramPresentationTheme) {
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
        theme = ChatInstantPageTheme.buildInstantPageTheme(for: presentation, isIncoming: true, isBubbled: false)
        layout = layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: width, horizontalInset: 0, theme: theme)
        fullHeight = layout.items.map(\.frame.maxY).max() ?? layout.contentSize.height
        var snapped: CGFloat = 0
        for item in layout.items {
            if case let .text(textValue) = item {
                for line in textValue.textItem.lines {
                    let bottom = textValue.frame.minY + line.frame.maxY
                    if bottom <= collapsedLimit { snapped = max(snapped, bottom) }
                }
            } else if item.frame.maxY <= collapsedLimit { snapped = max(snapped, item.frame.maxY) }
        }
        collapsedHeight = snapped > 0 ? snapped + 2 : collapsedLimit
    }
}

private final class TranslateRichPreviewControl: LoomHostProvider {
    private let host: TranslateHost, surface: ArticlePreview
    private weak var applied: TranslateRichLayout?
    private var height: CGFloat = 0
    var nativeHost: LoomHost { surface.view }
    init(host: TranslateHost, surface: ArticlePreview) { (self.host, self.surface) = (host, surface); surface.canCopy = false }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let preview = host.richPreview(element, width: element.frame.width) else { return }
        height = preview.height; surface.canCopy = preview.canCopy && element.style.selectable
        if applied !== preview.layout { applied = preview.layout; surface.update(layout: preview.layout.layout, theme: preview.layout.theme) }
    }
    func frame(for rect: CGRect) -> CGRect { CGRect(origin: rect.origin, size: CGSize(width: rect.width, height: min(rect.height, height))) }
}
