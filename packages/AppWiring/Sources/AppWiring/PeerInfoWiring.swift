import AppAnalytics
import AvatarEditorUI
import CallsUI
import ChatHistoryModel
import ChatListUI
import ChatUI
import FeatureScreensUI
import Foundation
import GroupCallScreenUI
import InputDataUI
import InviteLinksUI
import LoomUI
import PeerInfoUI
import PeerMediaUI
import PeerModerationUI
import PlatformServices
import Postbox
import StarsUI
import StoriesUI
import StatisticsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
import TelegramLinks
import TelegramUtils

extension GiftAlbumAssets: @retroactive PeerInfoGiftAlbums {}
extension PeerInfoSession: @retroactive ChatListPeerInfoController {}

extension StoryMediaSession: @retroactive PeerMediaMyStoriesPage, @retroactive PeerInfoStoryMediaController {}

public extension AppHooks {
    static func installProfile() {
        PeerInfoUIHooks.addBotAsMember = { context, bot, group, added, failed in
            let request = addBotAsMember(context: context, peer: bot, to: group)
            _ = pendingToast(request, for: context.window).start(error: failed, completed: { added(group.id) })
        }
        PeerInfoUIHooks.openForum = { ForumUI.open($0, addition: $1, context: $2) }
        PeerInfoUIHooks.selectReportReason = reportReasonSelector(context:)
        PeerInfoUIHooks.install()
        register(.peerInfoMakeInviteLinksManager, or: nil) { context, peerId in
            let store = InviteLinkStore.shared(context, peerId)
            return (store, store.state |> map { LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") == 1 ? $0.totalCount : $0.effectiveCount })
        }
        installFragments()
    }

    private static func installFragments() {
        var loading = Set<PeerId>()
        register(.peerInfoOpenFragment, or: ()) { context, input in
            let peerId = input.0
            guard loading.insert(peerId).inserted else { return }
            let subject: FragmentItemInfoScreenSubject
            switch input.1 {
            case let .username(value, _): subject = .username(value)
            case let .phoneNumber(value): subject = .phoneNumber(value)
            }
            let item = FragmentItemInitialData(context: context, peerId: peerId, subject: subject) |> deliverOnMainQueue |> afterDisposed { loading.remove(peerId) }
            _ = (peerInfoActionWait()?(item) ?? pendingToast(item, for: context.window)).startStandalone(next: { data in
                switch input.1 {
                case let .username(value, isMain):
                    if !isMain, let data {
                        LoomScreens.present("wallet.collectible", context: context, state: data.screenState)
                    } else {
                        let link = ShareLinkObject(context, link: "https://t.me/\(value)")
                        LoomScreens.present("share.modal", context: link.context, state: ["collectible": data?.usernameDetails ?? .null], native: ["share": link], window: context.window)
                    }
                case let .phoneNumber(value):
                    if let data {
                        LoomScreens.present("fragment.collectible", context: context, state: data.screenState)
                    } else {
                        input.2(formatPhoneNumber(context: context, number: value))
                    }
                }
            })
        }
    }
}

public func openVoiceChat(context: any AccountContextProtocol, peerId: PeerId, current: CachedChannelData.ActiveCall?, callJoinPeerId: PeerId?) {
    guard let activeCall = current else {
        createVoiceChat(context: context, peerId: peerId, canBeScheduled: true)
        return
    }
    let join: (PeerId, Date?, Bool) -> Void = { joinAs, _, _ in
        _ = requestOrJoinGroupCall(context: context, peerId: peerId, joinAs: joinAs, initialCall: activeCall, initialInfo: nil, joinHash: nil, reference: nil).start()
    }
    if let callJoinPeerId {
        join(callJoinPeerId, nil, false)
    } else { selectGroupCallJoiner(context: context, peerId: peerId, completion: join, waiting: peerInfoActionWait(link: true) ?? ambientInlineWait(context.window, bound: true)) }
}

func pushProfile<Context: AccountContextProtocol>(_ context: Context, _ peerId: PeerId, from screen: LoomScreenController? = nil, thread: ThreadInfo? = nil, stories: PeerExpiringStoryListContext? = nil, media: PeerMediaCollectionMode? = nil, album: Int32? = nil, reaction: MessageId? = nil, editing: Bool = false, origin: AnalyticsContext? = nil) {
    PeerInfoSession.push(navigation: screen?.navigationController ?? context.bindings.rootNavigation(), context: context, peerId: peerId, threadInfo: thread, stories: stories, source: reaction.map { .reaction($0) } ?? .none, mediaMode: media, albumId: album, initialState: editing ? .Edit : .Normal, analyticsContext: origin)
}
