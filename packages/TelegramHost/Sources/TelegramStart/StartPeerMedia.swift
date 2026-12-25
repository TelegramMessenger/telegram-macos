import PeerMediaPaging
import PeerMediaUI
import SwiftSignalKit
import TelegramContext
import TelegramEngineBackend
import TelegramMedia

enum StartPeerMedia {
    static func install() {
        var hooks = PeerMediaUIHooks(showInlineAudioPlayer: { _, _ in })
        hooks.sharedMedia = { context, input in
            guard let context = context as? StartContext else { return nil }
            return context.data.sharedMedia(settings: context.mediaContentSettings.get(), state: input.state, page: input.page, fetch: input.fetch, cancel: input.cancel, save: input.save)
        }
        hooks.searchMedia = { context, location, query, requests, delay in
            (context as? StartContext)?.data.searchMedia(peerMediaSearchMessages, location: location, query: query, loadMore: requests, pageDelay: delay) ?? .single([])
        }
        hooks.audioTracks = { context in
            guard let context = context as? StartContext else { return nil }
            return context.data.audioTracks(messages: peerMediaSearchMessages, results: sendAudioBotSearchResults, bot: { [weak context] in
                context?.appConfiguration.data?["music_search_username"] as? String
            }, artwork: { peerMediaMusicArtworkResource($0)?.id.stringRepresentation })
        }
        hooks.mediaHistory = { context, peerId, saved, input in
            (context as? StartContext)?.data.mediaHistory(peerId: peerId, saved: saved, observe: input.observe, page: input.page, vote: input.vote, close: input.close, reveal: input.reveal, search: input.search)
        }
        PeerMediaUIHooks.install(hooks)
    }
}
