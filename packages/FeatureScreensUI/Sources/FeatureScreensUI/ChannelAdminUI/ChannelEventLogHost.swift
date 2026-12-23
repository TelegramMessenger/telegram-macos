import ChatHistoryModel
import Foundation
import InAppSettings
import InputDataUI
import LoomCore; import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

func channelEventLogMessageWithTimestamp(_ message: Message, _ timestamp: Int32) -> Message {
    Message(stableId: message.stableId, stableVersion: message.stableVersion, id: message.id, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, groupInfo: message.groupInfo, threadId: message.threadId, timestamp: timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, customTags: [], forwardInfo: message.forwardInfo, author: message.author, text: message.text, attributes: message.attributes, media: message.media, peers: message.peers, associatedMessages: message.associatedMessages, associatedMessageIds: message.associatedMessageIds, associatedMedia: message.associatedMedia, associatedThreadInfo: message.associatedThreadInfo, associatedStories: message.associatedStories)
}

final class ChannelEventLogHost: LoomBoundLibrary {
    let context: any AccountContextProtocol
    let peer: EnginePeer
    let history: ChatEventLogHistoryHandle
    private var entries: [String: ChannelAdminEventLogEntry] = [:]
    private var requestID = 0, focusTargets: [Int: ChatFocusTarget] = [:]
    private var audio: APController?
    private var avatars: (any LoomPeerAvatarSource)?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peer: EnginePeer = arguments.native("peer"),
              let history = AppActions.perform(.chatMakeEventLogHistory, context, peer._asPeer()) else { return nil }
        (self.context, self.peer, self.history) = (context, peer, history)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.adopt(history.configuration)
        screen.state.merge(["chat": EventPeer(peer._asPeer()).loomValue, "accountId": .string(String(context.peerId.toInt64())), "dateSettings": LoomDateSettings.value,
                            "prefix": .string(context.meUrlPrefix), "canBan": .bool((peer._asPeer() as? TelegramChannel)?.hasPermission(.banMembers) == true)]) { $1 }
    }

    func attach(_ screen: LoomScreenController) {
        screen.centerBarFactory = { [context, peer] in Self.titleBar($0, context: context, peer: peer) }
    }

    func bind(_ call: LoomCall) -> () -> Void {
        let dispose = history.bind({ id in call.send("openPeer", [.string(String(id.toInt64()))]) }, { [context] id, message in
            let sensitive = message.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings) && !context.contentConfig.sensitiveContentEnabled
            let verify = context.contentConfig.canAdjustSensitiveContent && context.appConfiguration.getBoolValue("need_age_video_verification", orElse: false)
            call.send("requestMedia", [.string(String(id)), .bool(sensitive), .bool(verify)])
        }, { [weak self] target in
            guard let self else { return }
            self.requestID += 1
            self.focusTargets[self.requestID] = target
            call.send("focusMessage", [.int(self.requestID)])
        }, { [weak self] controller in
            self?.audio = controller as? APController
            call.send("playAudio", [])
        })
        if let view = call.ownerScreen?.loomView, avatars == nil {
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: view.images)
            self.avatars = avatars
            view.images = LoomMediaImages(fallback: avatars, itemForKey: { [weak self] id in
                guard let self, case let .changePhoto(_, photo)? = self.entries[id]?.event.action else { return nil }
                let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: Int64(id) ?? 0), representations: photo.0, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                return .init(media: image, dimensions: nil) { [account = self.context.account] scale in
                    chatMessagePhoto(account: account, imageReference: .standalone(media: image), toRepresentationSize: NSMakeSize(100, 100), scale: scale)
                }
            })
        }
        let appearance = (appearanceSignal |> deliverOnMainQueue).start(next: { _ in call.send("appearance", []) })
        return { dispose(); appearance.dispose() }
    }

    func page(_ events: [ChannelAdminEventLogEntry], more: Bool, complete: Bool) -> Value {
        entries = Dictionary(events.map { (String($0.event.id), $0) }, uniquingKeysWith: { first, _ in first })
        avatars?.replacePeers(events.compactMap { $0.peers[$0.event.peerId] })
        return AdminLogPage(events: events.map(AdminLogFact.init), more: more, complete: complete).loomValue
    }

    func messages(_ ids: [String], revealed: Set<String>, query: String, original: String) {
        history.update(ids.compactMap { id in
            guard let event = entries[id]?.event else { return nil }
            let message: Message
            switch event.action {
            case let .editMessage(previous, current):
                let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(.init(url: "", displayUrl: "", hash: 0, type: "edited", websiteName: original, title: nil, text: previous.text, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: true, imageIsVideoCover: false, image: previous.media.first as? TelegramMediaImage, file: previous.media.first as? TelegramMediaFile, story: nil, attributes: [], instantPage: nil)))
                message = current.withUpdatedMedia([webpage])
            case let .deleteMessage(m), let .sendMessage(m), let .updatePinned(.some(m)):
                message = channelEventLogMessageWithTimestamp(m, event.date)
            default: return nil
            }
            let additional = MessageEntryAdditionalData(highlightFoundText: .init(query: query, isMessage: true), eventLog: event, isRevealed: revealed.contains(id))
            return .MessageEntry(message, MessageIndex(message), true, theme.bubbled ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, additional, AutoplayMediaPreferences.defaultSettings))
        })
    }

    func menu(_ rows: Value, _ call: LoomCall) {
        let items = LoomMenuHost.items(rows, custom: { [self] fields in
            if let text = fields["translate"]?.asString {
                return LinkHooks.shared.globalLinkExecutor().translate?(text, context.window).map { [$0] } ?? []
            }
            guard let channel = peer._asPeer() as? TelegramChannel, channel.hasPermission(.banMembers), !channel.isChannel,
                  let event = fields["event"]?.asString.flatMap({ entries[$0] }), let id = fields["peer"]?.asString else { return [] }
            let member: Peer?, participant: ChannelParticipant?
            switch event.event.action {
            case let .deleteMessage(m), let .sendMessage(m), let .editMessage(_, m): member = m.author; participant = nil
            case let .participantToggleAdmin(_, p), let .participantToggleBan(_, p), let .participantInvite(p): member = p.peer._asPeer(); participant = p.participant
            default: member = event.peers[event.event.peerId]; participant = nil
            }
            guard let member, String(member.id.toInt64()) == id else { return [] }
            return AppActions.perform(.channelAdminParticipantModerationMenuItems, context, (channel, member, participant)) ?? []
        }) { call.send("menuPicked", [$0]) }
        call.ownerScreen?.loomView?.showMenu(items)
    }

    func openFilters(_ admins: [RenderedChannelParticipant], _ selection: Value, _ call: LoomCall) {
        let records = admins.map { item -> EventPeer in
            if case .creator = item.participant { return EventPeer(item.peer._asPeer(), creator: true) }
            return EventPeer(item.peer._asPeer())
        }
        LoomScreens.present("channel.eventfilter", context: context, state: ["model": EventAdmins(channel: peer._asPeer().isChannel, admins: records).loomValue, "selection": selection],
                            native: ["avatarPeers": admins.map { $0.peer._asPeer() }], onResult: { call.send("filtersApplied", [$0]) })
    }
    func openPeer(_ id: PeerId, _ call: LoomCall) {
        guard let navigation = call.ownerScreen?.navigationController else { return }
        AppActions.perform(.channelAdminPushPeerInfo, context, (navigation, id))
    }
    func focusMessage(_ id: Int, _ call: LoomCall) {
        guard let focus = focusTargets.removeValue(forKey: id), let navigation = call.ownerScreen?.navigationController else { return }
        if let page = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peer.id.toInt64()))], native: ["focus": focus as Any]) as? LoomScreenController { navigation.push(page) }
    }
    func playAudio() {
        guard let audio else { return }
        self.audio = nil
        AppActions.perform(.channelAdminPlayAudio, context, audio)
    }
    func restoreAudio(_ call: LoomCall) {
        guard let audio = AudioPlayerUIHooks.shared.getAudioPlayer(context), let navigation = call.ownerScreen?.navigationController, navigation.hasHeader(.audio) else { return }
        InlineAudioPlayer(controller: audio, context: context).show(in: navigation)
    }

    static func titleBar(_ screen: LoomScreenController, context: any AccountContextProtocol, peer: EnginePeer) -> LoomEmbeddedScreen? {
        guard let bar = LoomEmbeddedScreen(.bundled(id: "channel.eventlog.header", bundle: .module), environment: screen.environment, account: context, frame: .zero) else { return nil }
        bar.view.runtime.set("peerId", .string(String(peer.id.toInt64())))
        screen.observe("peerTitle") { [weak bar] in bar?.view.runtime.set("peerTitle", $0) }
        screen.observe("barStatus") { [weak bar] in bar?.view.runtime.set("barStatus", $0) }
        screen.observe("searching") { [weak bar] in _ = bar?.handle("setSearching", [$0]) }
        screen.hostedTextInputResponder = { [weak bar] in bar?.view.textInputResponder(id: "search") }
        bar.onEvent = { [weak bar, weak screen] event, args in
            if event == "focusSearch" { bar?.view.focusField(id: "search") }
            if event == "search" || event == "rightButton" { _ = screen?.handle(event, args) }
        }
        return bar
    }
}
