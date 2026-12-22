import AppAnalytics
import Foundation
import InAppSettings
import InputDataUI
import InputView
import LoomCore
import LoomTelegramAPI
import LoomUI
import ObjcUtils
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

private final class TranslateHost: LoomTranslateHost {
    let context: any AccountContextProtocol, origin: AnalyticsContext
    let translateInputMode, translateIsRichMessage: Bool
    let translateConfigMode, translateText: String
    let translateEntities: [Any], translateBlocks: [(String, [Any])]
    let translateMessageId: (peerId: Int64, namespace: Int32, id: Int32)?, translateAlwaysUsePeerId: Int64?, translateRichPage: Any?
    private let draft: ChatTextInputState?, onUse: ((ChatTextInputState) -> Void)?, onSend: ((ChatTextInputState) -> Void)?
    private let onUseRich: (([Block]) -> Void)?, onToneChanged: ((TranslationTone) -> Void)?, entireChat: (() -> Void)?
    private var translatedPage: InstantPage? { didSet { if oldValue != translatedPage { richLayoutCache = richLayoutCache.filter { $0.key == "original" } } } }
    private var collapsedHeight: CGFloat = 0, minimumWidth: CGFloat = 0, canCopy: Bool
    private var richLayoutCache: [String: (width: CGFloat, theme: ObjectIdentifier, layout: any TranslateRichLayout)] = [:]

    init(context: any AccountContextProtocol, origin: AnalyticsContext, text: String, entities: [MessageTextEntity], draft: ChatTextInputState?, configState: AppConfigTranslateState, messageId: MessageId?, isRichMessage: Bool, page: InstantPage?, onUse: ((ChatTextInputState) -> Void)?, onSend: ((ChatTextInputState) -> Void)?, onUseRich: (([Block]) -> Void)?, onToneChanged: ((TranslationTone) -> Void)?, translateEntireChat: (() -> Void)?, alwaysUsePeerId: PeerId?) {
        (self.context, self.origin, self.draft, self.onUse, self.onSend, self.onUseRich, self.onToneChanged, self.entireChat) = (context, origin, draft, onUse, onSend, onUseRich, onToneChanged, translateEntireChat)
        (translateInputMode, translateIsRichMessage, translateText, translateRichPage, canCopy, translateEntities) = (onUse != nil || onUseRich != nil, isRichMessage, text, page, messageId == nil, entities)
        translateConfigMode = switch configState { case .enabled: "enabled"; case .alternative: "alternative"; default: "disabled" }
        let input = inputState(text, entities); var inset = 0
        translateBlocks = cut_long_message(text, 1024).map { value in defer { inset += value.length }; return (value, input.subInputState(from: NSMakeRange(inset, value.length)).messageTextEntities()) }
        translateMessageId = messageId.map { ($0.peerId.toInt64(), $0.namespace, $0.id) }
        translateAlwaysUsePeerId = alwaysUsePeerId?.toInt64()
    }

    func translatePrepare(width: Double, collapsed: Double, minimum: Double) -> Double? {
        (collapsedHeight, minimumWidth) = (CGFloat(collapsed), CGFloat(minimum))
        return (translateRichPage as? InstantPage).flatMap { layoutRich(key: "original", page: $0, width: CGFloat(width))?.fullHeight }.map(Double.init)
    }
    func translateSetPage(_ page: Any?) { translatedPage = page as? InstantPage }
    func translateDisplayEntities(_ entities: [Any]) -> Value { LoomInputRichText.displayRecords(entities.compactMap { $0 as? MessageTextEntity }) }
    func translatePlainPreview(_ page: Any) -> (String, [Any]) { (page as? InstantPage).map(TranslateHooks.shared.richTextPlainPreview) ?? ("", []) }
    func translateObserveSettings(_ update: @escaping (String, String?, Bool, Any?, Value) -> Void) -> () -> Void {
        guard let id = translateAlwaysUsePeerId.map(PeerId.init) else { return {} }
        return (TranslateHooks.shared.observeAIEditorSettings(context.engine, id) |> take(1) |> deliverOnMainQueue).start(next: { s in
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
    func translateClearSettings() { if let id = translateAlwaysUsePeerId.map(PeerId.init) { TranslateHooks.shared.clearAIEditorSettings(context.account.postbox, id) } }
    func translateCloudStyle(mode: String, language: String, emojify: Bool, ref: Any?) -> Any? {
        let r = ref as? TelegramComposeAIMessageMode.CloudStyle.Reference
        let s: TranslateAIEditorSettings? = switch mode {
        case "translate": .init(kind: .translate, language: language, emojify: emojify, style: r)
        case "style": .init(kind: .style, emojify: emojify, style: r)
        case "fix": .init(kind: .fix)
        default: nil
        }
        return s.flatMap(TranslateHooks.shared.aiEditorCloudStyle)
    }
    func translateAlternative(text: String, from: String?, to: String, done: @escaping (String?, String?) -> Void) -> () -> Void {
        Translate.translateText(text: text, from: from, to: to).start(next: { done($0.detect, $0.result) }, error: { _ in done(nil, nil) }).dispose
    }
    func translateCopy(text: String, entities: [Any]) { origin.withPresentation { _ = copyRichTextToClipboard(inputState(text, entities.compactMap { $0 as? MessageTextEntity })) } }
    func translateApply(send: Bool, text: String, entities: [Any], page: Any?) {
        let marks = entities.compactMap { $0 as? MessageTextEntity }, original = translateEntities.compactMap { $0 as? MessageTextEntity }
        TranslateAnalytics.withPresentation(context, peerId: translateMessageId.map { PeerId($0.peerId) }, inherited: origin) { current in
            if !send, let onUseRich { if let page = page as? InstantPage { onUseRich(TranslateHooks.shared.richTextCoreBlocks(page)) } } else {
                let result = text == translateText && marks == original ? draft ?? inputState(text, marks) : inputState(text, marks)
                (send ? onSend : onUse)?(current.isExcluded || current.scope?.isValid != true ? result.excludingAnalytics : result)
            }
        }
    }
    func translateTone(_ tone: String) { origin.withPresentation { onToneChanged?(TranslationTone(rawValue: tone) ?? .neutral) } }
    func translateEntireChat() { origin.withPresentation { entireChat?() } }
    func translateOpenCocoon() { showAboutCocoonModal(context: context, analyticsContext: origin) }
    func translateEditStyle(_ style: Any?, done: @escaping (Int64?, Bool) -> Void) {
        origin.withPresentation { [context, origin] in
            LoomScreens.present("ai.style.edit", context: context, native: ["style": style as Any, "analyticsContext": origin], onResult: { result in
                guard case let .record(fields) = result, fields["saved"] == .bool(true) else { return }
                TranslateAnalytics.withPresentation(context, inherited: origin) { _ in done(fields["id"].flatMap { Int64($0.text) }, fields["deleted"] == .bool(true)) }
            })
        }
    }
    func richPreview(_ element: Element, width: CGFloat) -> (layout: any TranslateRichLayout, height: CGFloat, canCopy: Bool)? {
        guard let key = richKey(element), let page = key == "original" ? (translateRichPage as? InstantPage) : translatedPage,
              let layout = layoutRich(key: key, page: page, width: width) else { return nil }
        return (layout, key == "original" && element.style.maxHeight != nil ? min(layout.fullHeight, layout.collapsedHeight) : layout.fullHeight, canCopy)
    }
    private func layoutRich(key: String, page: InstantPage, width: CGFloat) -> (any TranslateRichLayout)? {
        let available = max(minimumWidth, width), themeKey = ObjectIdentifier(theme)
        if let cached = richLayoutCache[key], cached.width == available, cached.theme == themeKey { return cached.layout }
        guard let layout = TranslateHooks.shared.layoutRichPage(page, available, collapsedHeight, theme) else { return nil }
        richLayoutCache[key] = (available, themeKey, layout)
        return layout
    }
}

private final class TranslateRichPreviewControl: LoomNativeControl {
    private let host: TranslateHost, surface: any TranslateRichPreviewSurface
    private weak var applied: (any TranslateRichLayout)?
    private var height: CGFloat = 0
    var view: NSView { surface.view }
    init(host: TranslateHost, surface: any TranslateRichPreviewSurface) { (self.host, self.surface) = (host, surface); surface.canCopy = false }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let preview = host.richPreview(element, width: element.frame.width) else { return }
        height = preview.height; surface.canCopy = preview.canCopy && element.style.selectable
        if applied !== preview.layout { applied = preview.layout; surface.update(layout: preview.layout) }
    }
    func frame(for rect: CGRect) -> CGRect { CGRect(origin: rect.origin, size: CGSize(width: rect.width, height: min(rect.height, height))) }
}

extension FeatureLoomScreens {
    static func translation(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context, let text = args.state["text"]?.asString, let toLang = args.state["toLang"]?.asString else { return nil }
        let entities: [MessageTextEntity] = args.native("entities") ?? [], messageId: MessageId? = args.native("messageId")
        let onUse: ((ChatTextInputState) -> Void)? = args.native("onUse"), onSend: ((ChatTextInputState) -> Void)? = args.native("onSend")
        let onUseRich: (([Block]) -> Void)? = args.native("onUseRich"), richBlocks: [Block]? = args.native("richBlocks")
        let translateEntireChat: (() -> Void)? = args.native("translateEntireChat"), alwaysUsePeerId: PeerId? = args.native("alwaysUsePeerId")
        let inputMode = onUse != nil || onUseRich != nil, origin = TranslateAnalytics.capture(context, peerId: messageId?.peerId, inherited: args.native("analyticsContext"))
        let page: InstantPage? = args.native("richMessagePage") ?? richBlocks.flatMap(TranslateHooks.shared.richTextInstantPageFromBlocks)
        let filtered = onUse == nil ? entities : entities.filter { if case .FormattedDate = $0.type { return false }; return true }
        let host = TranslateHost(context: context, origin: origin, text: text, entities: filtered, draft: args.native("draft"), configState: .enabled, messageId: messageId, isRichMessage: args.state["rich"]?.isTruthy == true, page: page, onUse: onUse, onSend: onSend, onUseRich: onUseRich, onToneChanged: args.native("onToneChanged"), translateEntireChat: translateEntireChat, alwaysUsePeerId: alwaysUsePeerId)
        let language = inputMode ? UserDefaults.standard.string(forKey: "translate_input_last_to_lang") ?? toLang : toLang
        let seed: Value = [
            "isInputMode": .bool(inputMode), "dismissOnly": args.state["dismissOnly"] ?? false, "hasSend": .bool(onSend != nil),
            "hasTranslateEntireChat": .bool(translateEntireChat != nil), "isRich": .bool(page != nil), "canCopy": .bool(messageId == nil),
            "fromCode": args.state["from"] ?? "", "toCode": .string(Translate.normalizeLanguageCode(language)), "text": .string(text),
            "entities": LoomInputRichText.displayRecords(filtered), "fromRevealed": args.state["fromRevealed"] ?? false,
            "linkPrefix": .string(context.meUrlPrefix), "restoreSettings": .bool(alwaysUsePeerId != nil),
        ]
        return LoomScreenConfiguration(
            state: ["seed": seed, "usesStandaloneOriginalReveal": .bool(args.state["standalone"]?.isTruthy == true && entities.isEmpty && page == nil)],
            media: { element, _ in guard richKey(element) != nil, let s = TranslateHooks.shared.makeRichPreviewSurface(host.context) else { return nil }; return TranslateRichPreviewControl(host: host, surface: s) },
            mediaMeasure: { element, width in host.richPreview(element, width: width).map { CGSize(width: width, height: ceil($0.height)) } },
            modal: { screen, interactions, size in _ = screen.hostObject("translate.host") { host }; return origin.makeFeatureModal(screen, interactions, size) },
            meta: ["analytics": .string(inputMode ? "chat.ai_editor" : "chat.translation")]
        )
    }
}
