import Foundation
import AppAnalytics
import LoomUI
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import LoomCore

public enum PeerInfoFragmentSubject {
    case username(String, isMain: Bool)
    case phoneNumber(String)
}

public extension AppAction {
    static var peerInfoSendMoney: AppAction<(EngineRawPeer, AnalyticsContext), Void> { .init("peerInfo.sendMoney") }
    static var peerInfoPreloadPeerCard: AppAction<WalletCard, Void> { .init("peerInfo.preloadPeerCard") }
    static var peerInfoShowPeerBalance: AppAction<(EngineRawPeer, (() -> LoomHost?)?, AnalyticsContext), Void> { .init("peerInfo.showPeerBalance") }
    static var peerInfoMakeInviteLinksManager: AppAction<EnginePeer.Id, (raw: AnyObject, effectiveCount: Signal<Int32, NoError>)?> { .init("peerInfo.makeInviteLinksManager") }
    static var peerInfoOpenFragment: AppAction<(EnginePeer.Id, PeerInfoFragmentSubject, (String) -> Void), Void> { .init("peerInfo.openFragment") }
}

enum PeerInfoAppActions {
    static func openSimilarPeerChatObserved(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        context.pushChat(peerId, additional: true, analyticsContext: origin)
    }

    static func sendMoneyObserved(_ context: any AccountContextProtocol, _ peer: EngineRawPeer, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.peerInfoSendMoney, context, (peer, analyticsContext))
    }

    static func showPeerBalanceObserved(_ context: any AccountContextProtocol, _ peer: EngineRawPeer, _ morphSource: (() -> LoomHost?)?, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.peerInfoShowPeerBalance, context, (peer, morphSource, analyticsContext))
    }

    static func openQrStudioObserved(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id, _ morphSource: (() -> LoomHost?)?, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.featureOpenQrStudio, context, (peerId, morphSource, analyticsContext))
    }

    static func navigateToChatObserved(_ navigation: LoomNavigationHost?, _ context: any AccountContextProtocol, _ location: ChatLocation, _ mode: ChatMode, _ focus: ChatFocusTarget?, _ holder: Atomic<ChatLocationContextHolder?>?, action: ChatInitialAction? = nil, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: location.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        context.openChat(location, in: navigation, mode: mode, focus: focus, action: action, holder: holder, additional: true, analyticsContext: origin)
    }

    static func peerColors(_ peer: EngineRawPeer?, context: any AccountContextProtocol) -> Value {
        AppActions.perform(.featurePeerColors, context, peer.map(EnginePeer.init)) ?? .list([])
    }
}
