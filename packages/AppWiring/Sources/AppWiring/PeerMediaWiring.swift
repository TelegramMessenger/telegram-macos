import CallsUI
import ChatCore
import EntertainmentUI
import FeatureNavigation
import Foundation
import InputDataUI
import MediaRecorder
import NewsUI
import PeerMediaPaging
import PeerMediaUI
import PollResultsUI
import Postbox
import PremiumUI
import StarsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
import TelegramMedia
import TelegramScreenBackend

public enum AppHooks {
    public static func install() {
        FeatureNavigationHooks.install(featureNavigationHooks())
        PeerMediaUIHooks.install(peerMediaHooks())
        PeerPickerHooks.install(peerPickerHooks())
        PollResultsHooks.install(pollResultsHooks())
        VideoRecorderPresentationHooks.shared = videoRecorderPresentationHooks()
        CallsLoomScreens.register()
        var stars = StarsHooks()
        stars.premiumValueIsBusiness = { $0.isBusiness }
        StarsHooks.install(stars)
        AppActions.register(.chatInterfaceNewsFeedEnabled) { context, _ in newsFeedEnabled(context: context) }
    }
}

public func peerMediaHooks() -> PeerMediaUIHooks {
    var hooks = PeerMediaUIHooks()
    hooks.sharedMedia = { context, input in
        guard let context = context as? any AppAccountContext else { return nil }
        return context.loomAppData.sharedMedia(settings: context.mediaContentSettings.get(), state: input.state, page: input.page, fetch: input.fetch, cancel: input.cancel, save: input.save)
    }
    hooks.searchMedia = { context, location, query, requests, delay in
        (context as? any AppAccountContext)?.loomAppData.searchMedia(peerMediaSearchMessages, location: location, query: query, loadMore: requests, pageDelay: delay) ?? .single([])
    }
    hooks.audioTracks = { context in
        guard let context = context as? any AppAccountContext else { return nil }
        return context.loomAppData.audioTracks(messages: peerMediaSearchMessages, results: sendAudioBotSearchResults, bot: { [weak context] in
            context?.appConfiguration.data?["music_search_username"] as? String
        }, artwork: { peerMediaMusicArtworkResource($0)?.id.stringRepresentation })
    }
    hooks.mediaHistory = { context, peerId, saved, input in
        (context as? any AppAccountContext)?.loomAppData.mediaHistory(peerId: peerId, saved: saved, observe: input.observe, page: input.page, vote: input.vote, close: input.close, reveal: input.reveal, search: input.search)
    }
    return hooks
}
