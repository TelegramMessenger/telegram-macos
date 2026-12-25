import AppAnalytics
import Foundation
import InputDataUI
import LoomUI
import Postbox
import RichTextEditorCore
import TelegramContext
import TelegramCore
import TelegramTheme

public protocol TranslateRichLayout: AnyObject {
    var fullHeight: CGFloat { get }
    var collapsedHeight: CGFloat { get }
}

public protocol TranslateRichPreviewSurface: AnyObject {
    var view: LoomView { get }
    var canCopy: Bool { get set }
    func update(layout: any TranslateRichLayout)
}

public struct TranslateHooks {
    public var richTextInstantPageFromBlocks: ([Block]) -> InstantPage? = { _ in nil }
    public var richTextPlainPreview: (InstantPage) -> (String, [MessageTextEntity]) = { _ in ("", []) }
    public var richTextCoreBlocks: (InstantPage) -> [Block] = { _ in [] }
    public var layoutRichPage: (InstantPage, CGFloat, CGFloat, TelegramPresentationTheme) -> (any TranslateRichLayout)? = { _, _, _, _ in nil }
    public var makeRichPreviewSurface: (any AccountContextProtocol) -> (any TranslateRichPreviewSurface)? = { _ in nil }
    public init() {}
    public private(set) static var shared = TranslateHooks()
    public static func install(_ hooks: TranslateHooks) { shared = hooks }
}

enum TranslateAnalytics {
    static func capture(_ context: any AccountContextProtocol, peerId: PeerId? = nil, inherited: AnalyticsContext? = nil) -> AnalyticsContext {
        Analytics.shared.captureContext(engine: context.engine, peerId: peerId ?? context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
    }
    static func withPresentation<T>(_ context: any AccountContextProtocol, peerId: PeerId? = nil, inherited: AnalyticsContext, _ body: (AnalyticsContext) -> T) -> T {
        let current = capture(context, peerId: peerId, inherited: inherited)
        return current.withPresentation { body(current) }
    }
}

extension AnalyticsContext {
    func apply(to screen: LoomScreenController) {
        screen.analyticsContext = self
        screen.hostModal?.analyticsContext = self
    }
}
