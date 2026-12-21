import Cocoa
import AppAnalytics
import LoomAppKit
import Postbox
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

public extension AppAction where Input == (PeerId, AnalyticsContext), Output == Void {
    static var similarPeersOpenChat: Self { .init("similarPeers.openChat") }
}

public extension AppAction where Input == Void, Output == Bool {
    static var peerInfoHasWallet: Self { .init("peerInfo.hasWallet") }
}

public extension AppAction where Input == (Peer, AnalyticsContext), Output == Void {
    static var peerInfoSendMoney: Self { .init("peerInfo.sendMoney") }
}

public extension AppAction where Input == WalletCard, Output == Void {
    static var peerInfoPreloadPeerCard: Self { .init("peerInfo.preloadPeerCard") }
}

public extension AppAction where Input == (Peer, (() -> NSView?)?, AnalyticsContext), Output == Void {
    static var peerInfoShowPeerBalance: Self { .init("peerInfo.showPeerBalance") }
}

public struct PeerInfoProfileColors: Equatable {
    public let text: String
    public let background: String
    public let border: String
}

public extension AppAction where Input == (PeerId, Signal<PeerInfoProfileColors?, NoError>, AnalyticsContext), Output == LoomScreenHost? {
    static var peerInfoMakeGroupsInCommonController: Self { .init("peerInfo.makeGroupsInCommonController") }
}

public extension AppAction where Input == (PeerId, (() -> NSView?)?, AnalyticsContext), Output == Void {
    static var peerInfoOpenQrStudio: Self { .init("peerInfo.openQrStudio") }
}

public extension AppAction where Input == Peer, Output == Void {
    static var peerInfoPrefetchQrStudio: Self { .init("peerInfo.prefetchQrStudio") }
}

public extension AppAction where Input == (String?, String, String), Output == Void {
    static var peerInfoShowTranslateModal: Self { .init("peerInfo.showTranslateModal") }
}

public extension AppAction where Input == PeerId, Output == (raw: AnyObject, effectiveCount: Signal<Int32, NoError>)? {
    static var peerInfoMakeInviteLinksManager: Self { .init("peerInfo.makeInviteLinksManager") }
}

public extension AppAction where Input == (PeerId, Bool, AnyObject?), Output == (controller: LoomScreenHost, onComplete: Signal<PeerId?, NoError>)? {
    static var peerInfoMakeChannelVisibilityController: Self { .init("peerInfo.makeChannelVisibilityController") }
}

public extension AppAction where Input == Peer, Output == LoomScreenHost {
    static var peerInfoMakeChannelDiscussionSetupController: Self { .init("peerInfo.makeChannelDiscussionSetupController") }
}

public extension AppAction where Input == PeerId, Output == LoomScreenHost {
    static var peerInfoMakeWelcomeMessageController: Self { .init("peerInfo.makeWelcomeMessageController") }
}

public extension AppAction where Input == (PeerId, PeerAllowedReactions?, AvailableReactions?), Output == LoomScreenHost {
    static var peerInfoMakeGroupReactionsSettingsController: Self { .init("peerInfo.makeGroupReactionsSettingsController") }
}

public extension AppAction where Input == (PeerId, PeerAllowedReactions?, AvailableReactions, Int32?, Bool?), Output == Void {
    static var peerInfoShowChannelReactions: Self { .init("peerInfo.showChannelReactions") }
}

public extension AppAction where Input == (PeerId, MessageHistoryThreadData, Int64), Output == LoomScreenHost {
    static var peerInfoMakeForumTopicEditController: Self { .init("peerInfo.makeForumTopicEditController") }
}

public extension AppAction where Input == (PeerId, PeerInfoFragmentSubject, (String) -> Void), Output == Void {
    static var peerInfoOpenFragment: Self { .init("peerInfo.openFragment") }
}

public extension AppAction where Input == (PeerId, RenderedChannelParticipant, AnalyticsContext), Output == Void {
    static var peerInfoShowChannelParticipant: Self { .init("peerInfo.showChannelParticipant") }
}

public extension AppAction where Input == Peer?, Output == Value {
    static var peerInfoPeerColors: Self { .init("peerInfo.peerColors") }
}

public extension AppAction where Input == String, Output == String {
    static var peerInfoFormatPhoneNumber: Self { .init("peerInfo.formatPhoneNumber") }
}

public extension AppAction where Input == (PeerId, (Bool) -> Void), Output == Void {
    static var peerInfoShowDisableSharingModal: Self { .init("peerInfo.showDisableSharingModal") }
}

public extension AppAction where Input == (String, String), Output == Void {
    static var peerInfoExecuteNftLink: Self { .init("peerInfo.executeNftLink") }
}

public extension AppAction where Input == (LoomNavigationHost?, ChatLocation, ChatMode, ChatFocusTarget?, Atomic<ChatLocationContextHolder?>?, AnalyticsContext), Output == Void {
    static var peerInfoNavigateToChat: Self { .init("peerInfo.navigateToChat") }
}

enum PeerInfoAppActions {
    static func openSimilarPeerChatObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.similarPeersOpenChat, context, (peerId, origin))
    }

    static func sendMoneyObserved(_ context: any AccountContextProtocol, _ peer: Peer, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.peerInfoSendMoney, context, (peer, analyticsContext))
    }

    static func showPeerBalanceObserved(_ context: any AccountContextProtocol, _ peer: Peer, _ morphSource: (() -> NSView?)?, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.peerInfoShowPeerBalance, context, (peer, morphSource, analyticsContext))
    }

    static func makeGroupsInCommonControllerObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, profileTheme: Signal<PeerInfoRowTheme?, NoError> = .single(nil), analyticsContext: AnalyticsContext) -> LoomScreenHost? {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard let controller = AppActions.perform(.peerInfoMakeGroupsInCommonController, context, (peerId, profileTheme |> map { $0.map { PeerInfoProfileColors(text: PeerInfoLoomRowsItem.hex($0.textColor), background: PeerInfoLoomRowsItem.hex($0.backgroundColor), border: PeerInfoLoomRowsItem.hex($0.borderColor)) } }, origin)) ?? nil else { return nil }
        if let current = controller.analyticsContext, current.isExcluded || (!origin.isExcluded && current.scope?.isValid != true) {
            controller.analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: current)
        } else {
            controller.analyticsContext = origin
        }
        return controller
    }

    static func openQrStudioObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, _ morphSource: (() -> NSView?)?, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.peerInfoOpenQrStudio, context, (peerId, morphSource, analyticsContext))
    }

    static func showChannelParticipantObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, _ participant: RenderedChannelParticipant, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext).restricting(peerId: participant.peer.id).restricting(peerId: participant.participant.peerId)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.peerInfoShowChannelParticipant, context, (peerId, participant, origin))
    }

    static func showUserTagInfoObserved(_ context: any AccountContextProtocol, _ tag: String, _ authorName: String, _ groupName: String, _ badgeType: AdminBadgeType, _ canEditRank: Bool, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let badge = badgeType == .owner ? "owner" : badgeType == .admin ? "admin" : "member"
        let state: [String: Value] = [
            "tag": .string(tag),
            "authorName": .string(authorName),
            "groupName": .string(groupName),
            "badge": .string(badge),
            "canEditRank": .bool(canEditRank),
        ]
        if let modal = LoomScreens.modal("chat.member_tag_info", context: context, state: state) {
            modal.screen.analyticsContext = origin
            modal.analyticsContext = origin
            LoomScreens.present(modal, for: context.window)
        }
    }

    static func navigateToChatObserved(_ navigation: LoomNavigationHost?, _ context: any AccountContextProtocol, _ location: ChatLocation, _ mode: ChatMode, _ focus: ChatFocusTarget?, _ holder: Atomic<ChatLocationContextHolder?>?, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: location.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.peerInfoNavigateToChat, context, (navigation, location, mode, focus, holder, origin))
    }

    static func peerColors(_ peer: Peer?, context: any AccountContextProtocol) -> Value {
        AppActions.perform(.peerInfoPeerColors, context, peer) ?? .list([])
    }
}
