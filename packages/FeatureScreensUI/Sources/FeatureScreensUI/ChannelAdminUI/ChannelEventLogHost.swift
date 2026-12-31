import AdminLogFacts
import ChatHistoryModel
import Foundation
import InAppSettings
import InputDataUI
import InputView
import LoomApp; import LoomTelegram; import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMedia
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

extension EventPeer: LoomEncodableRecord {}

private struct EventAdmins: LoomEncodableRecord {
    var ready = true
    let channel: Bool, admins: [EventPeer]
}

private struct AdminLogPage: LoomEncodableRecord {
    let events: [AdminLogFact], more: Bool, complete: Bool
}

final class ChannelEventLogHost: LoomAppDataHost, LoomBoundLibrary {
    private let context: any AccountContextProtocol, peer: EnginePeer
    private var log: ChannelAdminEventLogContext?
    private let history: ChatEventLogHistoryHandle<LoomScreenConfiguration>
    private var entries: [String: ChannelAdminEventLogEntry] = [:]
    private var requestID = 0, focusTargets: [Int: ChatFocusTarget] = [:]
    private var audio: APController?
    private var avatars: (any LoomPeerAvatarSource)?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peer: EnginePeer = arguments.native("peer"),
              let history: ChatEventLogHistoryHandle<LoomScreenConfiguration> = AppActions.perform(.chatMakeEventLogHistory(), context, peer) else { return nil }
        (self.context, self.peer, self.history) = (context, peer, history)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.adopt(history.configuration)
        screen.state.merge(["chat": EventPeer(peer).loomValue, "accountId": .string(String(context.peerId.toInt64())), "dateSettings": LoomDateSettings.value,
                            "prefix": .string(context.meUrlPrefix), "canBan": .bool((peer._asPeer() as? TelegramChannel)?.hasPermission(.banMembers) == true)]) { $1 }
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("recentActions") { self }
        screen.centerBarFactory = { [context, peer] in Self.titleBar($0, context: context, peer: peer) }
    }

    func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard case let .recentActionsHistory(query, flags, admins) = request.fields else { return {} }
        let log = context.engine.peers.channelAdminEventLog(peerId: peer.id), unbind = bind(call)
        self.log = log
        let filter = ChannelAdminEventLogFilter(query: query.isEmpty ? nil : query, events: AdminLogEventsFlags(rawValue: UInt32(flags)), adminPeerIds: admins?.compactMap { Int64($0.text).map(EnginePeer.Id.init) })
        if filter.isEmpty { log.loadMoreEntries() } else { log.setFilter(filter) }
        let disposable = (log.get() |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, self.log === log else { return }
            update(page(result.0, more: result.1, complete: result.3))
        })
        return { disposable.dispose(); unbind() }
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .recentActionsLoadMore: log?.loadMoreEntries()
        case let .recentActionsMessages(ids, revealed, query, original): messages(ids.map(\.text), revealed: Set(revealed.map(\.text)), query: query, original: original)
        case .recentActionsMenu(let items): menu(.list(items), call)
        case .recentActionsOpenPeer(let id): if let id = Int64(id), let navigation = call.ownerScreen?.navigationController { context.openProfile(EnginePeer.Id(id), in: navigation) }
        case .recentActionsFocusMessage(let id): focusMessage(id, call)
        case .recentActionsPlayAudio: audio.take()?.show()
        case .recentActionsRestoreAudio:
            guard let audio = APController.current(context), let navigation = call.ownerScreen?.navigationController, navigation.hasBar(.audio) else { return }
            InlineAudioPlayer(controller: audio, context: context).show(in: navigation)
        default: break
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        guard case .recentActionsOpenFilters(let selection) = request.fields else { return }
        let admins = context.peerChannelMemberCategoriesContextsManager.members(peer.id, .admins, 5000) |> filter { !$0.loading || !$0.participants.isEmpty } |> take(1) |> deliverOnMainQueue
        call.onCancel(admins.start(next: { [context, peer] page in
            call.reply(.null)
            let admins = page.participants.map { item in
                if case .creator = item.participant { EventPeer(item.peer, creator: true) } else { EventPeer(item.peer) }
            }
            LoomScreens.present("channel.eventfilter", context: context, state: ["model": EventAdmins(channel: peer._asPeer().isChannel, admins: admins).loomValue, "selection": selection.map(Value.record) ?? .null],
                                native: ["avatarPeers": page.participants.map { $0.peer._asPeer() }], onResult: { call.send("filtersApplied", [$0]) })
        }).dispose)
    }

    private func bind(_ call: LoomCall) -> () -> Void {
        let dispose = history.bind({ id in call.send("openPeer", [.string(String(id.toInt64()))]) }, { [context] id, sensitive in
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
        if let view = call.ownerScreen?.platformView, avatars == nil {
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: view.images)
            self.avatars = avatars
            view.images = LoomMediaImages(fallback: avatars, itemForKey: { [weak self] id in
                guard let self, case let .changePhoto(_, photo)? = self.entries[id]?.event.action else { return nil }
                let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: Int64(id) ?? 0), representations: photo.0, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                return .init(media: image, dimensions: nil) { [account = self.context.account] scale in
                    chatMessagePhoto(account: account, imageReference: .standalone(media: image), toRepresentationSize: NSMakeSize(100, 100), scale: scale)
                }
            })
        }
        let appearance = (appearanceSignal |> deliverOnMainQueue).start(next: { _ in call.send("appearance", []) })
        return { dispose(); appearance.dispose() }
    }

    private func page(_ events: [ChannelAdminEventLogEntry], more: Bool, complete: Bool) -> Value {
        entries = Dictionary(events.map { (String($0.event.id), $0) }, uniquingKeysWith: { first, _ in first })
        avatars?.replacePeers(events.compactMap { $0.peers[$0.event.peerId] })
        return AdminLogPage(events: events.map { AdminLogFact(AdminLogItem($0), media: { $0.anyMedia.map(EngineMedia.init) }, reactionId: { $0.loomReaction.id }) }, more: more, complete: complete).loomValue
    }

    private func messages(_ ids: [String], revealed: Set<String>, query: String, original: String) {
        history.update(ids.compactMap { id in
            guard let entry = entries[id], let message = AdminLogItem(entry).message(original: original) else { return nil }
            let additional = MessageEntryAdditionalData(highlightFoundText: .init(query: query, isMessage: true), eventLog: entry.event, isRevealed: revealed.contains(id))
            return .MessageEntry(message, EngineMessage.Index(message), true, theme.bubbled ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, additional, AutoplayMediaPreferences.defaultSettings))
        })
    }

    private func menu(_ rows: Value, _ call: LoomCall) {
        let items = LoomMenuHost.items(rows, custom: { [self] fields in
            if let text = fields["translate"]?.asString {
                return (LinkHooks.executor as? TextViewInteractions)?.translate?(text, context.window).map { [$0] } ?? []
            }
            guard case let .channel(channel) = peer, channel.hasPermission(.banMembers), !channel.isChannel,
                  let event = fields["event"]?.asString.flatMap({ entries[$0] }), let id = fields["peer"]?.asString else { return [] }
            let (member, participant): (EnginePeer?, ChannelParticipant?) = switch event.event.action {
            case let .deleteMessage(m), let .sendMessage(m), let .editMessage(_, m): (m.author.map(EnginePeer.init), nil)
            case let .participantToggleAdmin(_, p), let .participantToggleBan(_, p), let .participantInvite(p): (p.peer, p.participant)
            default: (event.peers[event.event.peerId].map(EnginePeer.init), nil)
            }
            guard let member, String(member.id.toInt64()) == id else { return [] }
            return AppActions.perform(.featureParticipantModerationMenuItems, context, (channel, member, participant)) ?? []
        }) { call.send("menuPicked", [$0]) }
        call.ownerScreen?.platformView?.showMenu(items)
    }

    private func focusMessage(_ id: Int, _ call: LoomCall) {
        guard let focus = focusTargets.removeValue(forKey: id), let navigation = call.ownerScreen?.navigationController else { return }
        if let page = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peer.id.toInt64()))], native: ["focus": focus as Any]) as? LoomScreenController { navigation.push(page) }
    }

    static func titleBar(_ screen: LoomScreenController, context: any AccountContextProtocol, peer: EnginePeer) -> LoomEmbeddedScreen? {
        guard let bar = LoomEmbeddedScreen(.bundled(id: "channel.eventlog.header", bundle: .module), environment: screen.environment, account: context, frame: .zero, state: ["peerId": .string(String(peer.id.toInt64()))], mountsPlatformView: true) else { return nil }
        screen.observe("peerTitle") { [weak bar] in bar?.application.set(["peerTitle": $0]) }
        screen.observe("barStatus") { [weak bar] in bar?.application.set(["barStatus": $0]) }
        screen.observe("searching") { [weak bar] in _ = bar?.handle("setSearching", [$0]) }
        screen.hostedTextInputResponder = { [weak bar] in bar?.platformView.textInputResponder(id: "search") }
        bar.onEvent = { [weak bar, weak screen] event, args in
            if event == "focusSearch" { bar?.platformView.focusField(id: "search", selectAll: false) }
            if event == "search" || event == "rightButton" { _ = screen?.handle(event, args) }
        }
        return bar
    }
}
