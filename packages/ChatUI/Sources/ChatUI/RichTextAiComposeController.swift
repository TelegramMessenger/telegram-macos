import AppAnalytics
import Foundation
import InputDataUI
import LoomCore; import LoomAppKit
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class RichMessageDraft {
    let page = Atomic<(Int, InstantPage)?>(value: nil)
    let origin: AnalyticsContext
    private let engine: TelegramEngine
    private let peerId: EnginePeer.Id

    init(_ context: any AccountContextProtocol, _ inherited: AnalyticsContext?) {
        engine = context.engine
        peerId = context.peerId
        origin = Analytics.shared.captureContext(engine: engine, peerId: peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
    }

    public func generate(_ edited: Bool, _ id: Int?, _ signal: Signal<(Value, InstantPage?), NoError>) -> Signal<Value, NoError> {
        if edited { origin.scope?.exclude() }
        guard let id else { return .never() }
        _ = page.swap(nil)
        let ancestry = Analytics.shared.captureContext(engine: engine, peerId: peerId, inherited: origin)
        return ancestry.preservingPresentation(signal |> map { [page] result, preview in
            if let preview { _ = page.swap((id, preview)) }
            return result
        })
    }
}

func RichTextAiComposeController(context: any AccountContextProtocol, analyticsContext: AnalyticsContext? = nil, completion: @escaping (InstantPage) -> Void) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let draft = RichMessageDraft(context, analyticsContext)
    let origin = draft.origin
    var cache = RichTextPreviewLayoutCache<Int>()
    cache.account = context
    func preview(_ key: Int, _ width: CGFloat) -> RichTextPreviewLayout? {
        guard let (id, value) = draft.page.with({ $0 }), key == id else { return nil }
        return cache.layout(key: key, width: width) { value }
    }
    return LoomScreens.make(.bundled(id: "chat.rich_editor.ai_compose", bundle: .module), environment: environment, account: context, media: { [weak context] element, _ in
        guard let slot = RichTextPreviewControl.slot(element) else { return nil }
        return RichTextPreviewControl(context: context, key: slot.id, inline: slot.inline, previewLayout: preview)
    }, mediaMeasure: { element, width in
        guard let slot = RichTextPreviewControl.slot(element), let layout = preview(slot.id, width) else { return nil }
        return CGSize(width: width, height: slot.inline == (layout.inlineHeight != nil) ? ceil(layout.height) : 0)
    }, modal: { screen, interactions, size in
        _ = screen.hostObject("messages.composeRich") { draft }
        screen.analyticsContext = origin
        let modal = LoomScreenModal(screen, modalInteractions: interactions, size: size)
        modal.analyticsContext = origin
        return modal
    }, onResult: { [weak context] result in
        guard let context, let (id, value) = draft.page.swap(nil), id == result.asInt else { return }
        withChatPresentation(context, context.peerId, inherited: origin) { _ in completion(value) }
    }) as? LoomScreenModal
}
