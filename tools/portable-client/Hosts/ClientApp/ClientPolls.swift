import ChatPollRules
import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientPolls {
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let voters: ((MessageId, TelegramMediaPoll) -> PollVoterPages.Source)?
    private var drafts: [String: (isChannel: Bool, send: (Value) -> Void)] = [:]
    private var pages: [MessageId: PollVoterPages] = [:]

    init(_ engine: TelegramEngine, labels: ClientLabels, voters: ((MessageId, TelegramMediaPoll) -> PollVoterPages.Source)?) {
        (self.engine, self.labels, self.voters) = (engine, labels, voters)
    }

    func open(isChannel: Bool, _ send: @escaping (Value) -> Void) -> String {
        let session = UUID().uuidString
        drafts[session] = (isChannel, send)
        return session
    }

    func close(_ session: String) { drafts[session] = nil }

    private static func message(_ peer: String, _ id: Int) -> MessageId? {
        guard let peer = Int64(peer), let id = Int32(exactly: id) else { return nil }
        return MessageId(peerId: PeerId(peer), namespace: Namespaces.Message.Cloud, id: id)
    }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<LoomAppDataUpdate, NoError>? {
        switch fields {
        case let .pollPreset(session): return drafts[session].map { .single(LoomAppDataUpdate(["isChannel": .bool($0.isChannel), "isQuiz": .null])) }
        case .pollAttachments: return .single(LoomAppDataUpdate([:]))
        case let .pollVoters(peer, id):
            guard let id = Self.message(peer, id) else { return nil }
            return PollVoterPages.observe(id, engine: engine, source: voters, title: labels.person, entities: { LoomInputRichText.records($0) }, isCopyProtected: { $0.isCopyProtectionEnabled || ClientHistory.copyProtected($1 as? CachedUserData) },
                                          opened: { [weak self] in self?.pages[id] = $0 }, closed: { [weak self] in if self?.pages[id] === $0 { self?.pages[id] = nil } })
        default: return nil
        }
    }

    func perform(_ fields: LoomActionRequest.Fields, _ call: LoomCall) -> Bool {
        switch fields {
        case let .rewritePoll(_, event, _): call.send(event, [.null])
        case let .sendPoll(session, event, draft):
            guard let send = drafts.removeValue(forKey: session)?.send else { return true }
            send(.record(draft))
            call.send(event, [])
        case let .loadPollVoters(peer, id, option): Self.message(peer, id).flatMap { pages[$0] }?.load(option)
        case let .copyPollText(peer, id, field): Self.message(peer, id).flatMap { pages[$0] }?.copy(field) { text, _ in _ = Screen.copy(text) }
        default: return false
        }
        return true
    }

    static func message(_ draft: Value, account: PeerId, threadId: Int64?, reply: MessageId?) -> EnqueueMessage {
        let state = NewPollState(draft: draft, media: [:], input: LoomInputRichText.state).forSending(isPremium: false), text = state.descriptionState.trimmed.textInputState(), entities = text.messageTextEntities()
        return .message(text: text.inputText, attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)], inlineStickers: [:], mediaReference: .standalone(media: state.media(accountPeerId: account)), threadId: threadId,
                        replyToMessageId: reply.map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) }, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
    }
}

extension ClientPages {
    func makePoll(isChannel: Bool, _ send: @escaping (Value) -> Void) {
        let polls = account.polls, session = polls.open(isChannel: isChannel, send)
        guard let screen = make("poll.new", ["session": .string(session)], extend: { [weak self] in self?.connectPoll($0) }) else { return polls.close(session) }
        show(screen, button: "Modal.Send", focus: ["question"], size: CGSize(width: 340, height: 600), cancelled: { polls.close(session) }) { _ in polls.close(session) }
    }

    func showVoters(_ id: MessageId) {
        let state: [String: Value] = ["peerId": .string(String(id.peerId.toInt64())), "messageId": .int(Int(id.id)), "dateSettings": Self.dateSettings]
        guard let screen = make("poll.results", state) else { return }
        show(screen, size: CGSize(width: 340, height: 600)) { [weak self] in if let id = $0.asString.flatMap(Int64.init) { self?.profile(PeerId(id)) } }
    }

    private static var dateSettings: Value {
        let order = DateFormatter.dateFormat(fromTemplate: "MdY", options: 0, locale: SystemLanguage.current.locale) ?? "", mark = [".", "/", "-"].first(where: order.contains) ?? "."
        return ["h12": false, "monthFirst": .bool(order.contains("M\(mark)d")), "separator": .string(mark)]
    }

    private func connectPoll(_ libraries: LoomLibraries) {
        func text(_ arguments: [Value], _ index: Int) -> String { arguments.indices.contains(index) ? arguments[index].asString ?? "" : "" }
        libraries.implementAction("ui.publish") { arguments, call in
            if let id = arguments.first?.fields?["visible"]?.asList?.first { call.send("quizAnchor", [id]) }
        }
        libraries.implementAction("ui.tooltip") { [weak self] arguments, _ in self?.toast(text(arguments, 1)) }
        libraries.implementAction("ui.menu") { [weak self] arguments, call in
            guard text(arguments, 0) != "attachPicked" else { return self?.unavailable() ?? () }
            self?.choose(arguments.count > 1 ? arguments[1].asList ?? [] : []) { call.send(text(arguments, 0), [$0]) }
        }
        libraries.implementAction("ui.pickDate") { [weak self] arguments, call in
            let ahead = arguments.count > 4 ? arguments[4].asDouble ?? 0 : 0
            self?.pickMoment(from: Date().timeIntervalSince1970 + ahead, title: text(arguments, 2), button: text(arguments, 3)) { call.send(text(arguments, 0), [$0]) }
        }
        libraries.implementAction("ui.modal") { [weak self] arguments, call in
            guard let self, text(arguments, 0) == "app.country_picker", arguments.count > 2, let selected = arguments[1].fields?["selected"], let limit = arguments[1].fields?["limit"] else { return self?.unavailable() ?? () }
            guard let screen = self.make("app.country_picker", ["selected": selected, "limit": limit]) else { return }
            self.show(screen, button: "SelectCountries.OK", size: CGSize(width: 340, height: 480), isAbove: true) { call.send(text(arguments, 2), [$0]) }
        }
    }

    private func pickMoment(from start: Double, title: String, button: String, _ done: @escaping (Value) -> Void) {
        let screen = make("app.date_picker", ["mode": "date", "start": .double(start)]) { [weak self] libraries in
            libraries.implementSource("peers.peer") { _, _, emit in
                emit(.null)
                return {}
            }
            libraries.implementAction("ui.pickDay") { arguments, call in
                guard arguments.count > 2, let event = arguments[0].asString else { return }
                self?.pickDay(arguments[2].asDouble) { call.send(event, [$0]) }
            }
        }
        guard let screen else { return }
        show(screen, title: title, button: button, size: CGSize(width: 330, height: 200), isAbove: true) { if let date = $0.fields?["date"]?.asInt { done(.int(date)) } }
    }
}

extension ChatPollRules {
    var canSend: Bool { collectsAnswers && isButtonEnabled && !vote.isSending }
    var showsVoters: Bool { poll.publicity == .public && total > 0 && (poll.isClosed || isVoted) }
}

extension ClientMain {
    func offerAttachments(to place: PeerAndThreadId, isScheduled: Bool, files: @escaping (Bool) -> Void) {
        let _ = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: place.peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self, let peer = peer?._asPeer(), self.history?.place == place else { return }
            let channel = peer as? TelegramChannel, isGroup = self.labels.isGroup(peer)
            let facts: Value = ["saved": .bool(peer.id == self.account.peerId), "group": .bool(isGroup), "monoforum": .bool(channel?.isMonoForum == true), "mainBot": .bool((peer as? TelegramUser)?.botInfo != nil),
                                "channelCanPost": .bool(channel?.hasPermission(.sendText) == true), "pollBanned": .bool(ClientHistory.isBanned(peer, .banSendPolls))]
            self.app.choose(self.menus.items("client.attach", ["photos": true, "files": true, "peer": facts], supported: isScheduled ? ["photos", "files"] : ["photos", "files", "poll"])) { [weak self] in
                if $0 == "poll" { self?.makePoll(in: place, isChannel: channel != nil && !isGroup) } else { files($0 == "photos") }
            }
        })
    }

    private func makePoll(in place: PeerAndThreadId, isChannel: Bool) {
        guard let history, history.place == place else { return }
        pages.makePoll(isChannel: isChannel) { [weak self, account] draft in
            var reply: MessageId?
            if let self, self.history === history {
                self.draft {
                    reply = $0.reply?.id
                    $0.reply = nil
                }
                self.persistDraft()
            }
            history.send([ClientPolls.message(draft, account: account.peerId, threadId: place.threadId, reply: reply)])
        }
    }

    func history(_ history: ClientHistory, voters id: MessageId) { pages.showVoters(id) }
}
