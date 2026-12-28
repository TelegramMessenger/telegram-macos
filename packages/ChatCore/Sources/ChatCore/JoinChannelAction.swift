import InputDataUI
import FeatureNavigation
import AppAnalytics
import Postbox
import SwiftSignalKit
import Foundation; import LoomCore; import LoomUI; import PlatformServices
import TelegramContext
import TelegramCore

public func joinChannel(context: any AccountContextProtocol, peerId: PeerId) {
    joinChannel(context: context, peerId: peerId, analyticsContext: nil)
}

public func joinChannel(context: any AccountContextProtocol, peerId: PeerId, analyticsContext: AnalyticsContext?) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    let signal = context.engine.peers.joinChannel(peerId: peerId, hash: nil) |> take(1) |> deliverOnMainQueue
    _ = origin.preservingPresentation(withLoomSpinner(signal, progress: LoomSpinnerBinding.current, window: context.window)).start(next: { outcome in
        switch outcome {
        case .joined:
            LoomAppUI.success(for: context.window, seconds: 1.5)
        case let .webView(webView):
            ChatNavigationHooks.openJoinChatBotWebViewObserved(context, webView.botPeer.id, webView.url, webView.queryId, peerId, analyticsContext: origin)
        }
    }, error: { error in
        presentJoinChannelError(error, context: context, analyticsContext: origin)
    })
}

public func presentJoinChannelError(_ error: JoinChannelError, context: any AccountContextProtocol, analyticsContext: AnalyticsContext? = nil) {
    if case .tooMuchJoined = error {
        FeatureNavigationAppActions.showInactiveChannelsObserved(context, .join, analyticsContext: analyticsContext ?? Analytics.shared.unresolvedContext())
        return
    }
    let spec = ChatPresentationDocument.actions.record("joinError", ["error": .string("\(error)")])
    if let toast = spec?["toast"]?.asString {
        LoomAppUI.toast(toast, title: spec?["title"]?.asString, for: context.window)
    } else if let text = spec?["text"]?.asString {
        LoomAppUI.info(text, for: context.window)
    }
}
