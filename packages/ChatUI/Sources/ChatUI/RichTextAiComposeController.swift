import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

public final class RichMessageDraft: LoomScreenLibrary, LoomPageBackend {
    let page = Atomic<(Int, InstantPage)?>(value: nil)
    let origin: AnalyticsContext
    private let context: any AccountContextProtocol
    private var cache = RichTextPreviewLayoutCache<Int>()

    init(_ context: any AccountContextProtocol, _ inherited: AnalyticsContext?) {
        self.context = context
        origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
        cache.account = context
    }

    public func observe(_ request: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .composeRich(payload, edited) = request.fields else { return nil }
        if edited { origin.scope?.exclude() }
        guard case let .record(fields) = payload, let id = fields["id"]?.asInt, let prompt = fields["prompt"]?.asString else {
            return {}
        }
        _ = page.swap(nil)
        let ancestry = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
        let result = Signal<(Value, InstantPage?), NoError> { [engine = context.engine] subscriber in
            var received = false
            let request = engine.messages.composeRichMessageWithAI(instantPage: nil, customPrompt: prompt)
            return (request |> take(1) |> deliverOnMainQueue).start(next: { page in
                received = true
                subscriber.putNext((["id": .int(id), "hasPage": true], page))
            }, error: { error in
                subscriber.putNext((["id": .int(id), "error": .string(String(describing: error))], nil))
            }, completed: {
                if !received { subscriber.putNext((["id": .int(id)], nil)) }
            })
        }
        return ancestry.preservingPresentation(result |> map { [page] value, preview in
            if let preview { _ = page.swap((id, preview)) }
            return value
        }).start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.media = { [weak self] element, _ in
            guard let self, let slot = RichTextPreviewControl.slot(element) else { return nil }
            return RichTextPreviewControl(context: context, key: slot.id, inline: slot.inline) { [weak self] in self?.preview($0, $1) }
        }
        screen.mediaMeasure = { [weak self] element, width in
            guard let slot = RichTextPreviewControl.slot(element), let layout = self?.preview(slot.id, width) else { return nil }
            return CGSize(width: width, height: slot.inline == (layout.inlineHeight != nil) ? ceil(layout.height) : 0)
        }
    }

    public func attach(_ screen: LoomScreenController) {
        screen.analyticsContext = origin
        screen.hostModal?.analyticsContext = origin
    }

    private func preview(_ key: Int, _ width: CGFloat) -> RichTextPreviewLayout? {
        guard let (id, value) = page.with({ $0 }), key == id else { return nil }
        return cache.layout(key: key, width: width) { value }
    }
}
