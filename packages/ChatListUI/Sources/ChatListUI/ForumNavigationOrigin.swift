import ChatModeTypes
import AppAnalytics
import InputDataUI
import Foundation; import LoomCore; import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import LoomUI

private final class ForumControllerOrigin {
    let context: AnalyticsContext
    let presentation: AnalyticsPresentation

    init(_ context: AnalyticsContext) {
        self.context = context
        self.presentation = context.beginPresentation()
    }
}

private enum ForumControllerOriginKey: LoomControllerAttachmentKey { typealias Value = ForumControllerOrigin }

final class ForumNavigationOrigin {
    let context: AnalyticsContext?

    init(context: any AccountContextProtocol, peerId: PeerId, inherited: AnalyticsContext?) {
        self.context = inherited.map {
            Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: $0)
        }
    }

    func perform<T>(_ action: () -> T) -> T {
        let presentation = context?.beginPresentation()
        defer { presentation?.end() }
        return action()
    }

    func preserving<Value, Failure>(_ signal: Signal<Value, Failure>) -> Signal<Value, Failure> {
        return context?.preservingPresentation(signal) ?? signal
    }

    func bind(_ controller: LoomScreenHost) {
        guard let context else { return }
        if let chat = (controller as? LoomScreenController)?.pageSession as? any ChatPane {
            chat.inheritAnalyticsContext(context)
        } else {
            let previous = controller[attachment: ForumControllerOriginKey.self]
            let inherited = previous.flatMap { $0.context.isExcluded || !context.isExcluded ? $0.context : nil }
            let binding = ForumControllerOrigin(inherited ?? context)
            controller[attachment: ForumControllerOriginKey.self] = binding
            controller.analyticsContext = binding.context
        }
    }
}
