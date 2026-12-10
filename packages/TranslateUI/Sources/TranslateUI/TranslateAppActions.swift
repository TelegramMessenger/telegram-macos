import AppAnalytics
import Cocoa
import Postbox
import RichTextEditorCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

public struct TranslateAIEditorSettings: Equatable {
    public enum Kind: Int32 {
        case translate = 0
        case style = 1
        case fix = 2
    }

    public let kind: Kind
    public let language: String?
    public let emojify: Bool
    public let style: TelegramComposeAIMessageMode.CloudStyle.Reference?

    public init(kind: Kind, language: String? = nil, emojify: Bool = false, style: TelegramComposeAIMessageMode.CloudStyle.Reference? = nil) {
        self.kind = kind
        self.language = language
        self.emojify = emojify
        self.style = style
    }
}

public protocol TranslateRichLayout: AnyObject {
    var fullHeight: CGFloat { get }
    var collapsedHeight: CGFloat { get }
}

public protocol TranslateRichPreviewSurface: AnyObject {
    var view: NSView { get }
    var canCopy: Bool { get set }
    func update(layout: any TranslateRichLayout)
}

public struct TranslateHooks {
    public var aiEditorCloudStyle: (TranslateAIEditorSettings) -> AiComposeChatStyle? = { _ in nil }
    public var clearAIEditorSettings: (Postbox, PeerId) -> Void = { _, _ in }
    public var observeAIEditorSettings: (TelegramEngine, PeerId) -> Signal<TranslateAIEditorSettings?, NoError> = { _, _ in .single(nil) }
    public var applyMessageEntities: ([TextEntitiesMessageAttribute], String, any AccountContextProtocol, CGFloat, Bool, Bool) -> NSAttributedString = { _, text, _, _, _, _ in NSAttributedString(string: text) }
    public var richTextInstantPageFromBlocks: ([Block]) -> InstantPage? = { _ in nil }
    public var richTextPlainPreview: (InstantPage) -> (String, [MessageTextEntity]) = { _ in ("", []) }
    public var richTextCoreBlocks: (InstantPage) -> [Block] = { _ in [] }
    public var layoutRichPage: (InstantPage, CGFloat, CGFloat, TelegramPresentationTheme) -> (any TranslateRichLayout)? = { _, _, _, _ in nil }
    public var makeRichPreviewSurface: (any AccountContextProtocol) -> (any TranslateRichPreviewSurface)? = { _ in nil }

    public init() {}

    private static var _shared: TranslateHooks?

    public static var shared: TranslateHooks {
        if let value = _shared {
            return value
        }
        return TranslateHooks()
    }

    public static func install(_ hooks: TranslateHooks) {
        _shared = hooks
    }
}

public extension AppAction where Input == AnalyticsContext, Output == Void {
    static var translateShowAboutCocoonModal: Self { .init("translate.showAboutCocoonModal") }
}

public extension AppAction where Input == (String, AnalyticsContext), Output == Void {
    static var translateShareLink: Self { .init("translate.shareLink") }
}

public extension AppAction where Input == (String, String, AnalyticsContext), Output == Void {
    static var translateFollowResolvedName: Self { .init("translate.followResolvedName") }
}

public extension AppAction where Input == (Control, AnalyticsContext, (TelegramMediaFile) -> Void), Output == Void {
    static var translateShowStyleEmojiPicker: Self { .init("translate.showStyleEmojiPicker") }
}

enum TranslateAppActions {
    static func showAboutCocoonModal(_ context: any AccountContextProtocol, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.translateShowAboutCocoonModal, context, origin)
    }

    static func shareLink(_ context: any AccountContextProtocol, _ link: String, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.translateShareLink, context, (link, origin))
    }

    static func followResolvedName(_ handle: String, _ username: String, _ context: any AccountContextProtocol, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.translateFollowResolvedName, context, (handle, username, origin))
    }

    static func showStyleEmojiPicker(_ context: any AccountContextProtocol, _ control: Control, analyticsContext: AnalyticsContext, selected: @escaping (TelegramMediaFile) -> Void) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let completion: (TelegramMediaFile) -> Void = { file in
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            selected(file)
        }
        AppActions.perform(.translateShowStyleEmojiPicker, context, (control, origin, completion))
    }
}
