import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import AudioPlayerUI
import AudioPlayerCore
import ChannelSettingsUI
import InputDataUI
import InviteLinksUI
import PeerInfoUI
import TelegramContext

extension PremiumConfiguration: PeerInfoPremiumConfiguration {

}

func installPeerInfoUIHooks() {
    var hooks = PeerInfoUIHooks(showInlineAudioPlayer: { controller, context in
        let context = context as! AccountContext
        let object = InlineAudioPlayerView.ContextObject(controller: controller, context: context)
        context.sharedContext.showInlinePlayer(object)
    }, showProfileMusicPlayerList: { context, peer, musicFile, savedMusic, profileSavedMusic in
        let context = context as! AccountContext
        guard let controller = context.sharedContext.getAudioPlayer() as? APProfileSavedController,
              controller.profileMusicContext === profileSavedMusic, controller.account.id == context.account.id else { return }
        if let playlist = audioPlayerListLoomController(context: context, player: controller, source: .profile(peer, musicFile, savedMusic, profileSavedMusic)) {
            showModal(with: playlist, for: context.window)
        }
    }, activeProfileMusic: { context, peerId in
        let context = context as! AccountContext
        guard let controller = context.sharedContext.getAudioPlayer() as? APProfileSavedController, controller.peer.id == peerId, controller.account.id == context.account.id else {
            return nil
        }
        var playing: TelegramMediaFile?
        if let entry = controller.currentSong?.entry, case let .savedMusic(reference, _) = entry {
            playing = reference.media
        }
        return (controller.currentState, controller.profileMusicContext, playing)
    })
    hooks.profileMusicPlayback = { context, peerId in
        let context = context as! AccountContext
        let accountId = context.account.id
        return context.sharedContext.inlineAudioController |> mapToSignal { controller in
            guard let controller = controller as? APProfileSavedController, controller.peer.id == peerId, controller.account.id == accountId else {
                return .single(nil)
            }
            return controller.playbackPlayer
        }
    }
    hooks.profileMusicTrack = { context, peerId in
        let context = context as! AccountContext
        let accountId = context.account.id
        return context.sharedContext.inlineAudioController |> deliverOnMainQueue |> mapToSignal { controller -> Signal<ProfileMusicTrack?, NoError> in
            guard let controller = controller as? APProfileSavedController, controller.peer.id == peerId, controller.account.id == accountId else {
                return .single(nil)
            }
            return controller.playbackPlayer |> deliverOnMainQueue |> mapToSignal { [weak controller] player -> Signal<ProfileMusicTrack?, NoError> in
                guard let player, case let .savedMusic(reference, _)? = controller?.currentSong?.entry else {
                    return .single(nil)
                }
                return player.status |> map { status in
                    ProfileMusicTrack(file: reference.media, playing: status.status == .playing && status.generationTimestamp > 0)
                }
            }
        }
    }
    PeerInfoUIHooks.install(hooks)
    AppActions.register(.peerInfoMakeInviteLinksManager) { context, peerId in
        let manager = InviteLinkPeerManager(context: context, peerId: peerId)
        manager.loadNext()
        return (manager, manager.state |> map { $0.effectiveCount })
    }
    AppActions.register(.channelVisibilityMakeExportedInvitationController) { context, input in
        guard let invitation = input.0._invitation, let manager = input.3 as? InviteLinkPeerManager else { return nil }
        return ExportedInvitationController(invitation: invitation, peerId: input.1, isChannel: input.2, accountContext: context, manager: manager, context: manager.importer(for: invitation))
    }
    AppActions.register(.channelVisibilityInvitationImporters) { _, input in
        guard let manager = input.0 as? InviteLinkPeerManager, let invitation = input.1._invitation else { return .single([]) }
        return manager.importer(for: invitation).joined.state |> map { $0.importers.prefix(3).compactMap { $0.peer.peer } }
    }
}
