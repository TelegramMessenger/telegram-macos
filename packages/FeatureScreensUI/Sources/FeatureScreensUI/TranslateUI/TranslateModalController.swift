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
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

private func richKey(_ element: Element) -> String? {
    guard element.style.image.hasPrefix("translate.rich:") else { return nil }
    let key = String(element.style.image.dropFirst("translate.rich:".count))
    return key == "original" || key.hasPrefix("translated_") ? key : nil
}

func inputState(_ text: String, _ entities: [MessageTextEntity]) -> ChatTextInputState {
    let end = text.utf16.count
    return ChatTextInputState(inputText: text, selectionRange: end ..< end, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities)))
}

final class TranslateHost: LoomBoundLibrary, LoomPageBackend {
    let context: any AccountContextProtocol, origin: AnalyticsContext
    let inputMode, isRichMessage: Bool, text: String, entities: [MessageTextEntity], blocks: [(String, [MessageTextEntity])]
    let messageId: MessageId?, settingsPeerId: PeerId?, richPage: InstantPage?
    let tasks = DisposableSet(), request = MetaDisposable(), reload = MetaDisposable()
    var styles: [String: CloudStyle] = [:], restoredStyle: CloudStyle.Reference?, cache: [RequestKey: Output] = [:], output: Output?
    var currentRevision = 0, saveRevision = 0
    lazy var translateBlock: TranslateBlock = { [context] in TranslateHost.translate(context.engine, $0, $1, from: $2, to: $3, tone: $4) }
    private let draft: ChatTextInputState?, onUse: ((ChatTextInputState) -> Void)?, onSend: ((ChatTextInputState) -> Void)?
    private let onUseRich: (([Block]) -> Void)?, onToneChanged: ((TranslationTone) -> Void)?, entireChat: (() -> Void)?
    var translatedPage: InstantPage? { didSet { if oldValue != translatedPage { richLayoutCache = richLayoutCache.filter { $0.key == "original" } } } }
    private var collapsedHeight: CGFloat = 0, minimumWidth: CGFloat = 0
    var canCopy: Bool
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
        (inputMode, isRichMessage, self.text, richPage, canCopy, self.entities) = (onUse != nil || onUseRich != nil, arguments.state["rich"]?.isTruthy == true, text, page, messageId == nil, filtered)
        let input = inputState(text, filtered); var inset = 0
        blocks = cut_long_message(text, 1024).map { value in defer { inset += value.length }; return (value, input.subInputState(from: NSMakeRange(inset, value.length)).messageTextEntities()) }
        (self.messageId, settingsPeerId) = (messageId, alwaysUsePeerId)
        let language = inputMode ? UserDefaults.settings.string(forKey: "translate_input_last_to_lang") ?? toLang : toLang
        state = ["seed": [
            "isInputMode": .bool(inputMode), "dismissOnly": arguments.state["dismissOnly"] ?? false, "hasSend": .bool(onSend != nil),
            "hasTranslateEntireChat": .bool(entireChat != nil), "isRich": .bool(page != nil), "canCopy": .bool(messageId == nil),
            "fromCode": arguments.state["from"] ?? "", "toCode": .string(Translate.normalizeLanguageCode(language)), "text": .string(text),
            "entities": LoomInputRichText.displayRecords(filtered), "fromRevealed": arguments.state["fromRevealed"] ?? false,
            "linkPrefix": .string(context.meUrlPrefix), "restoreSettings": .bool(alwaysUsePeerId != nil),
        ], "usesStandaloneOriginalReveal": .bool(arguments.state["standalone"]?.isTruthy == true && entities.isEmpty && page == nil)]
    }

    deinit {
        tasks.dispose()
        request.dispose()
        reload.dispose()
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(state) { $1 }
        screen.meta["analytics"] = inputMode ? "chat.ai_editor" : "chat.translation"
        screen.media = { [weak self] element, _ in
            guard let self, richKey(element) != nil, let surface = ArticlePreview() else { return nil }
            surface.view.layer?.masksToBounds = true
            surface.context = context
            return TranslateRichPreviewControl(host: self, surface: surface)
        }
        screen.mediaMeasure = { [weak self] element, width in self?.richPreview(element, width: width).map { CGSize(width: width, height: ceil($0.height)) } }
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("page") { self }
        origin.apply(to: screen)
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .translateBegin(width, collapsed, minimum):
            (collapsedHeight, minimumWidth) = (CGFloat(collapsed), CGFloat(minimum))
            call.send("prepared", [richPage.map { .double(Double(layoutRich(key: "original", page: $0, width: CGFloat(width)).fullHeight)) } ?? .null])
            begin(call)
        case let .translateRemember(language): if inputMode { UserDefaults.settings.set(language, forKey: "translate_input_last_to_lang") }
        case let .translateTone(id): origin.withPresentation { onToneChanged?(TranslationTone(rawValue: id) ?? .neutral) }
        case let .translateSave(mode, language, style, emoji): save(mode, language, reference(style), emoji, call)
        case let .translateRequest(revision, mode, source, language, style, prompt, emoji):
            run(revision, RequestKey(mode: mode, source: source, language: language, style: reference(style), prompt: prompt, emoji: emoji), TranslationTone(rawValue: style) ?? .neutral, call)
        case .translateCopy: if canCopy, let output { origin.withPresentation { _ = copyRichTextToClipboard(inputState(output.text, output.entities)) } }
        case .translateEntireChat: origin.withPresentation { entireChat?() }
        case let .translateApply(send): if let output { apply(output, send) }
        case .translateOpenCocoon: context.openFeaturePage("cocoon", analytics: origin)
        case let .translateEditStyle(id): editStyle(id, call)
        case let .translateDeleteStyle(id, forAll):
            guard case let .custom(style)? = styles[id]?.content else { break }
            let messages = context.engine.messages
            let deletion = forAll && style.isCreator ? messages.deleteAITextStyle(id: style.id, accessHash: style.accessHash) : messages.unsaveAITextStyle(id: style.id, accessHash: style.accessHash)
            _ = origin.preservingPresentation(deletion).startStandalone()
            styles[id] = nil
        default: return false
        }
        return true
    }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? { nil }
    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { false }

    private func apply(_ output: Output, _ send: Bool) {
        TranslateAnalytics.withPresentation(context, peerId: messageId?.peerId, inherited: origin) { current in
            if !send, let onUseRich { if let page = output.page { onUseRich(coreBlocks(fromOutgoing: richTextOutgoing(from: page).blocks)) } } else {
                let state = inputState(output.text, output.entities), result = output.text == text && output.entities == entities ? draft ?? state : state
                (send ? onSend : onUse)?(current.isExcluded || current.scope?.isValid != true ? result.excludingAnalytics : result)
            }
        }
    }
    fileprivate func richPreview(_ element: Element, width: CGFloat) -> (layout: TranslateRichLayout, height: CGFloat, canCopy: Bool)? {
        guard let key = richKey(element), let page = key == "original" ? richPage : translatedPage else { return nil }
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
