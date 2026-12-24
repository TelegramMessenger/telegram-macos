import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

extension ClientSample {
    static let trip = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(12))
    private static let guide = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(11)), accessHash: .personal(11), firstName: "Trip Guide", lastName: nil, username: "trip_guide_sample", phone: nil, photo: [],
                                            botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    private static let commands = [BotCommand(text: "weather", description: "The forecast for the lake"), BotCommand(text: "wake", description: "Ring at a time you choose"), BotCommand(text: "map", description: "The way to the cabin")]

    private static func option(_ index: Int) -> Data { Data([UInt8(index)]) }

    static func poll(_ id: Int64, _ question: String, _ options: [(text: String, votes: Int32)], quiz: Int? = nil, multiple: Bool = false, isPublic: Bool = true, chosen: Set<Int> = [], closed: Bool = false, solution: String? = nil) -> TelegramMediaPoll {
        let voters = options.enumerated().map { TelegramMediaPollOptionVoters(selected: chosen.contains($0), opaqueIdentifier: option($0), count: $1.votes, isCorrect: $0 == quiz) }
        let results = TelegramMediaPollResults(voters: voters, totalVoters: options.reduce(0) { $0 + $1.votes }, recentVoters: [], solution: solution.map { TelegramMediaPollResults.Solution(text: $0, entities: []) }, hasUnseenVotes: false, canViewStats: false)
        return poll(id, question, options.enumerated().map { TelegramMediaPollOption(text: $1.text, entities: [], opaqueIdentifier: option($0), date: nil, addedBy: nil) }, kind: quiz == nil ? .poll(multipleAnswers: multiple) : .quiz(multipleAnswers: multiple),
                    publicity: isPublic ? .public : .anonymous, correct: quiz.map { [option($0)] }, results: results, closed: closed)
    }

    private static func poll(_ id: Int64, _ question: String, _ options: [TelegramMediaPollOption], kind: TelegramMediaPollKind, publicity: TelegramMediaPollPublicity, correct: [Data]?, results: TelegramMediaPollResults, closed: Bool) -> TelegramMediaPoll {
        TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: id), publicity: publicity, kind: kind, text: question, textEntities: [], options: options, correctAnswers: correct, results: results, isClosed: closed, deadlineTimeout: nil,
                          deadlineDate: nil, pollHash: 0, openAnswers: false, revotingDisabled: false, shuffleAnswers: false, hideResultsUntilClose: false, isCreator: false, attachedMedia: nil, restrictToSubscribers: false, countries: [])
    }

    private static func keys(_ rows: [[(String, ReplyMarkupButtonAction, ReplyMarkupButton.Style?)]], _ flags: ReplyMarkupMessageFlags) -> ReplyMarkupMessageAttribute {
        ReplyMarkupMessageAttribute(rows: rows.map { ReplyMarkupRow(buttons: $0.map { ReplyMarkupButton(title: $0.0, titleWhenForwarded: nil, action: $0.1, style: $0.2) }) }, flags: flags, placeholder: nil)
    }

    static func fillInteractive(_ transaction: Transaction, own: Peer, people: [TelegramUser], now: Int32) {
        let group = TelegramGroup(id: trip, title: "Lake Weekend", photo: [], participantCount: 5, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: now - 900_000, version: 1)
        transaction.updatePeersInternal([group, guide]) { $1 }
        let members = [people[0], people[1], people[2]].map(\.id) + [own.id, guide.id]
        transaction.updatePeerCachedData(peerIds: [trip]) { _, _ -> CachedPeerData? in
            CachedGroupData().withUpdatedParticipants(CachedGroupParticipants(participants: [.creator(id: people[0].id, rank: nil)] + members.dropFirst().map { .member(id: $0, invitedBy: people[0].id, invitedAt: now, rank: nil) }, version: 1))
                .withUpdatedBotInfos([CachedPeerBotInfo(peerId: guide.id, botInfo: BotInfo(description: "", photo: nil, video: nil, commands: commands, menuButton: .commands, privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil))])
        }
        func reactions(_ values: [(MessageReaction.Reaction, Int32, Bool)], _ recent: [(Int, MessageReaction.Reaction)] = []) -> ReactionsMessageAttribute {
            ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: values.enumerated().map { MessageReaction(value: $1.0, count: $1.1, chosenOrder: $1.2 ? $0 : nil) },
                                      recentPeers: recent.map { .init(value: $0.1, isLarge: false, isUnseen: false, isMy: false, peerId: people[$0.0].id, timestamp: now) }, topPeers: [])
        }
        let menu = keys([[("Check in", .callback(requiresPassword: false, data: MemoryBuffer(data: Data("toast".utf8))), .init(color: .success, iconFileId: nil)), ("Cancel trip", .callback(requiresPassword: false, data: MemoryBuffer(data: Data("alert".utf8))), .init(color: .danger, iconFileId: nil))],
                         [("Open the map", .url("https://telegram.org/faq"), nil)], [("Copy the code", .copyText(payload: "LAKE-42"), nil), ("Ask here", .switchInline(samePeer: true, query: "weather", peerTypes: []), nil)]], [.inline])
        let panel = keys([[("Weather", .text, nil), ("Packing list", .text, nil)], [("Share my number", .requestPhone, nil)]], [.once])
        let lines: [(author: Peer, text: String, media: [Media], attributes: [MessageAttribute])] = [
            (people[0], "The cabin is booked for Saturday", [], [reactions([(.builtin("👍"), 12, false), (.builtin("❤"), 5, true), (.custom(8902), 3, false), (.builtin("🔥"), 1, false)])]),
            (own, "I can drive, three seats are free", [], [reactions([(.builtin("🔥"), 2, false)], [(0, .builtin("🔥")), (1, .builtin("🔥"))])]),
            (people[1], "", [poll(1, "Which day suits you best?", [("Friday evening", 3), ("Saturday morning", 6), ("Sunday, but only if the weather stays dry", 2)])], []),
            (people[2], "", [poll(2, "What should we bring?", [("Firewood", 4), ("Board games", 7), ("A kayak", 1)], multiple: true, isPublic: false)], []),
            (own, "", [poll(3, "Shall we stop for lunch on the way?", [("Yes", 8), ("No", 3)], chosen: [0])], [reactions([(.builtin("👏"), 4, true)])]),
            (people[0], "", [poll(4, "How deep is the lake?", [("12 metres", 2), ("48 metres", 5), ("110 metres", 3)], quiz: 1, isPublic: false, solution: "Divers measured 48 metres at the north shore.")], []),
            (guide, "Your cabin is ready. What would you like to do?", [], [menu]),
            (guide, "Pick a topic below", [], [panel]),
        ]
        let stored = lines.enumerated().map { index, line in
            var flags: StoreMessageFlags = line.author.id == own.id ? [] : [.Incoming]
            if line.author.id == guide.id, index == lines.count - 1 { flags.insert(.TopIndexable) }
            return StoreMessage(id: MessageId(peerId: trip, namespace: Namespaces.Message.Cloud, id: Int32(index + 1)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now - 900_000 + Int32(index) * 60, flags: flags, tags: [],
                                globalTags: [], localTags: [], forwardInfo: nil, authorId: line.author.id, text: line.text, attributes: line.attributes, media: line.media)
        }
        keep(stored, in: trip, last: Int32(lines.count), transaction)
    }

    private static func change(_ postbox: Postbox, _ id: MessageId, _ update: @escaping (TelegramMediaPoll) -> TelegramMediaPoll) -> Signal<TelegramMediaPoll?, NoError> {
        postbox.transaction { transaction in
            guard let old = transaction.getMessage(id)?.media.lazy.compactMap({ $0 as? TelegramMediaPoll }).first else { return nil }
            let new = update(old)
            transaction.updateMessage(id) { message in
                .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: message.tags,
                                     globalTags: message.globalTags, localTags: message.localTags, forwardInfo: nil, authorId: message.author?.id, text: message.text, attributes: message.attributes, media: [new]))
            }
            return new
        }
    }

    static func vote(_ postbox: Postbox, _ id: MessageId, _ answers: [Data]) -> Signal<TelegramMediaPoll?, RequestMessageSelectPollOptionError> {
        change(postbox, id) { old in
            let before = old.results.voters ?? [], wasIn = before.contains(where: \.selected)
            let voters = before.map { voter in
                let selected = answers.contains(voter.opaqueIdentifier)
                return TelegramMediaPollOptionVoters(selected: selected, opaqueIdentifier: voter.opaqueIdentifier, count: (voter.count ?? 0) + (selected ? 1 : 0) - (voter.selected ? 1 : 0), isCorrect: voter.isCorrect)
            }
            let results = TelegramMediaPollResults(voters: voters, totalVoters: (old.results.totalVoters ?? 0) + (answers.isEmpty ? 0 : 1) - (wasIn ? 1 : 0), recentVoters: [], solution: old.results.solution, hasUnseenVotes: false, canViewStats: false)
            return poll(old.pollId.id, old.text, old.options, kind: old.kind, publicity: old.publicity, correct: old.correctAnswers, results: results, closed: old.isClosed)
        } |> castError(RequestMessageSelectPollOptionError.self) |> delay(0.3, queue: .mainQueue())
    }

    static func close(_ postbox: Postbox, _ id: MessageId) -> Signal<Void, NoError> {
        change(postbox, id) { poll($0.pollId.id, $0.text, $0.options, kind: $0.kind, publicity: $0.publicity, correct: $0.correctAnswers, results: $0.results, closed: true) } |> map { _ in }
    }

    static func answer(_ data: MemoryBuffer?) -> Signal<MessageActionCallbackResult, MessageActionCallbackError> {
        let isAlert = data?.makeData() == Data("alert".utf8)
        return .single(isAlert ? .alert("The trip can be cancelled until Friday.") : .toast("You are checked in")) |> delay(0.2, queue: .mainQueue())
    }
}
