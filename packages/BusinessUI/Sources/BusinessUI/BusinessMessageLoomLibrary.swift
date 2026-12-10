import AppAnalytics
import ChatModeTypes
import Foundation
import HiddenChatHooks
import PeerAvatarHooks
import FeatureNavigation
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public enum BusinessMessageType: String {
    case away
    case greetings

    var title: String {
        switch self {
        case .away: return L.business.awayMessageTitle
        case .greetings: return L.business.greetingMessageTitle
        }
    }

    var analytics: AnalyticsScreen {
        switch self {
        case .away: return .settingsBusinessAway
        case .greetings: return .settingsBusinessGreeting
        }
    }
}

enum BusinessMessageLoomLibrary {
    private static let categories: [(TelegramBusinessRecipients.Categories, ChatListFilterPeerCategories)] = [
        (.existingChats, .existingChats),
        (.newChats, .newChats),
        (.contacts, .contacts),
        (.nonContacts, .nonContacts),
    ]

    static func make(context: any AccountContextProtocol, type: BusinessMessageType) -> (LoomLibraries, any FeaturePeerAvatarSource) {
        let libraries = LoomLibraries([LoomTelegramLibraries.businessMessage])
        let images = FeaturePeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { size in
            size.width == 50 ? .avatar(15) : .avatar(.text)
        })
        let visibility = FeatureHiddenChatsHooks.context(for: context.account)
        let contacts = context.engine.data.get(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false))
        var contactIds: Set<PeerId> = []

        libraries.implementSource("businessMessage.data") { _, _, update in
            let saved: Signal<Value, NoError>
            let names: [String]
            switch type {
            case .away:
                names = ["away", "_away"]
                saved = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessAwayMessage(id: context.peerId))
                |> map { state(away: $0) }
            case .greetings:
                names = ["hello", "_hello"]
                saved = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessGreetingMessage(id: context.peerId))
                |> map { state(greeting: $0) }
            }

            let shortcuts = context.engine.accountData.shortcutMessageList(onlyRemote: false)
            let myPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
            let subscription = (combineLatest(saved |> take(1), shortcuts, myPeer, contacts) |> deliverOnMainQueue).start(next: { saved, shortcuts, myPeer, contacts in
                contactIds = Set(contacts.peers.map(\.id))
                let peer = myPeer?._asPeer()
                if let peer { images.update([peer]) }
                let savedShortcut = fields(saved)["shortcutId"]?.asInt
                let shortcut = shortcuts.items.first { savedShortcut != nil && $0.id.map(Int.init) == savedShortcut }
                    ?? shortcuts.items.first { names.contains($0.shortcut) }
                update(.record(["saved": saved, "shortcut": preview(shortcut, peer: peer, context: context)]))
            })
            return { subscription.dispose() }
        }

        libraries.implementSource("businessMessage.recipients") { args, _, update in
            let ids = peerIds(args.first)
            guard !ids.isEmpty else {
                update(.list([]))
                return {}
            }
            let peers = visibility.visibility |> mapToSignal { visible in
                context.account.postbox.transaction { transaction -> [Peer] in
                    let categories = ids.filter(isCategory).map {
                        TelegramFilterCategory(category: .init(rawValue: Int32($0.id._internalGetInt64Value())))
                    }
                    let chats = ids.filter { !isCategory($0) && visible.allowsActivity(from: $0) }.compactMap {
                        transaction.getPeer($0)
                    }
                    return categories + chats
                }
            }
            let subscription = (combineLatest(peers, contacts) |> deliverOnMainQueue).start(next: { peers, contacts in
                images.update(peers)
                let contactIds = Set(contacts.peers.map(\.id))
                update(.list(peers.map { recipient($0, contacts: contactIds) }))
            })
            return { subscription.dispose() }
        }

        libraries.implement("businessMessage.now") { _ in
            .int(Int(Date().timeIntervalSince1970))
        }
        libraries.implement("businessMessage.dateLabel") { args in
            guard let timestamp = timestamp(args.first) else { return .string("") }
            return .string(stringForMediumDate(timestamp: timestamp))
        }
        libraries.implementAction("businessMessage.openEditor") { args, _ in
            let id = args.first?.asInt.flatMap(Int32.init(exactly:))
            let messages = AutomaticBusinessMessageSetupChatContents(
                context: context,
                kind: type == .away ? .awayMessageInput : .greetingMessageInput,
                shortcutId: id
            )
            AppActions.perform(.businessOpenCustomChat, context, (.customChatContents(contents: messages), nil))
        }
        libraries.implementAction("businessMessage.deleteShortcut") { args, _ in
            guard let id = args.first?.asInt.flatMap(Int32.init(exactly:)) else { return }
            context.engine.accountData.deleteMessageShortcuts(ids: [id])
        }
        libraries.implementAction("businessMessage.pickRecipients") { args, call in
            guard args.count == 3 else { return }
            let event = args[0].text
            let mode = args[1].text
            let ids = peerIds(args[2])
            let isVisible: (PeerId) -> Bool = { isCategory($0) || visibility.current.allowsActivity(from: $0) }
            let request = BusinessSelectChatsRequest(
                categories: [mode == "selected" ? .newChats : .existingChats, .contacts, .nonContacts],
                categoriesTopSeparator: L.business.messageSelectPeersChatTypes,
                categoriesBottomSeparator: L.business.messageSelectPeersChats,
                selected: Set(ids.filter(isVisible)),
                contacts: contactIds,
                limit: 100,
                limitReachedText: L.business.selectPeersLimit,
                excludePeerIds: [context.peerId],
                callback: { selection in
                    let selected = Set(selection)
                    let retained = ids.filter { !isVisible($0) && !selected.contains($0) }
                    call.send(event, [.string(mode), packedIds(selection + retained)])
                    return .complete()
                }
            )
            AppActions.perform(.businessSelectChats, context, request)
        }
        libraries.implementAction("businessMessage.save") { args, _ in
            guard args.count == 2 else { return }
            save(args[0], shortcutId: args[1].asInt.flatMap(Int32.init(exactly:)), type: type, context: context)
        }
        return (libraries, images)
    }

    static func state(away: TelegramBusinessAwayMessage? = nil, greeting: TelegramBusinessGreetingMessage? = nil) -> Value {
        let recipients = away?.recipients ?? greeting?.recipients
        let ids = recipients.map { recipients in
            categories.compactMap { flag, category in
                recipients.categories.contains(flag) ? TelegramFilterCategory(category: category).id : nil
            } + recipients.additionalPeers.sorted()
        } ?? []
        let includes = recipients?.exclude == false
        let schedule: String
        var start: Value = .null
        var end: Value = .null
        switch away?.schedule {
        case .outsideWorkingHours:
            schedule = "outside"
        case let .custom(beginTimestamp, endTimestamp):
            schedule = "custom"
            start = .int(Int(beginTimestamp))
            end = .int(Int(endTimestamp))
        case .always, .none:
            schedule = "always"
        }
        return .record([
            "enabled": .bool(away != nil || greeting != nil),
            "shortcutId": (away?.shortcutId ?? greeting?.shortcutId).map { .int(Int($0)) } ?? .null,
            "recipientMode": .string(includes ? "selected" : "all"),
            "include": packedIds(includes ? ids : []),
            "exclude": packedIds(includes ? [] : ids),
            "schedule": .string(schedule),
            "start": start,
            "end": end,
            "offline": .bool(away?.sendWhenOffline ?? true),
            "period": .int(greeting?.inactivityDays ?? 7),
        ])
    }

    static func preview(_ shortcut: ShortcutMessageList.Item?, peer: Peer?, context: any AccountContextProtocol) -> Value {
        guard let shortcut else { return .null }
        let topMessage = shortcut.topMessage._asMessage()
        let preview = AppActions.perform(.featureChatListMessagePreview, context, topMessage) ?? NSAttributedString(string: topMessage.text)
        return .record([
            "id": shortcut.id.map { .int(Int($0)) } ?? .null,
            "avatar": .string(peer.map { FeaturePeerAvatars.name($0.id) } ?? ""),
            "title": .string(peer?.displayTitle ?? ""),
            "spans": .list(BusinessQuickReplyLoomLibrary.previewSpans(preview)),
            "count": .int(shortcut.totalCount),
        ])
    }

    static func recipient(_ peer: Peer, contacts: Set<PeerId>) -> Value {
        let id = String(peer.id.toInt64())
        let markSize = peerStatusControlSize(peer, left: false)
        let hasLeftMark = hasPeerStatusControl(peer, left: true)
        return .record([
            "id": .string(id),
            "title": .string(peer.displayTitle),
            "avatar": .string(FeaturePeerAvatars.name(peer.id)),
            "isContact": peer is TelegramFilterCategory ? .null : .bool(contacts.contains(peer.id)),
            "mark": .string(markSize == nil ? "" : "peerStatus:\(id)"),
            "markWidth": .int(Int(markSize?.width ?? 16)),
            "leftMark": .string(hasLeftMark ? "peerStatus:\(id):left" : ""),
            "trust": .string(peerTrustLabel(peer) ?? ""),
        ])
    }

    private static func hasPeerStatusControl(_ peer: Peer, left: Bool) -> Bool {
        (peer.isVerified || peer.isScam || peer.isFake || peer.isPremium || peer.emojiStatus != nil) && !left || (left && peer.verificationIconFileId != nil)
    }

    private static func peerStatusControlSize(_ peer: Peer, left: Bool) -> NSSize? {
        guard hasPeerStatusControl(peer, left: left) else { return nil }
        var addition: NSSize = .zero
        if peer.isScam || peer.isFake {
            addition.width += 20
        }
        if peer.isVerified && peer.emojiStatus != nil, !left {
            addition.width += 18
        }
        return NSMakeSize(16 + addition.width, 16 + addition.height)
    }

    private static func peerTrustLabel(_ peer: Peer) -> String? {
        if peer.isScam {
            return L.voiceOver.commonScam
        }
        if peer.isFake {
            return L.voiceOver.commonFake
        }
        if peer.isVerified || peer.verificationIconFileId != nil {
            return L.voiceOver.commonVerified
        }
        return nil
    }

    private static func save(_ draft: Value, shortcutId: Int32?, type: BusinessMessageType, context: any AccountContextProtocol) {
        let draft = fields(draft)
        guard let enabled = draft["enabled"] else { return }
        guard enabled.isTruthy else {
            switch type {
            case .away:
                _ = context.engine.accountData.updateBusinessAwayMessage(awayMessage: nil).startStandalone()
            case .greetings:
                _ = context.engine.accountData.updateBusinessGreetingMessage(greetingMessage: nil).startStandalone()
            }
            return
        }
        guard let shortcutId else { return }
        let exclude = draft["recipientMode"]?.text == "all"
        let ids = Set(peerIds(draft[exclude ? "exclude" : "include"]))
        let flags = categories.reduce(into: TelegramBusinessRecipients.Categories()) { flags, item in
            if ids.contains(TelegramFilterCategory(category: item.1).id) { flags.insert(item.0) }
        }
        let recipients = TelegramBusinessRecipients(categories: flags, additionalPeers: Set(ids.filter { !isCategory($0) }), excludePeers: [], exclude: exclude)
        switch type {
        case .away:
            let schedule: TelegramBusinessAwayMessage.Schedule
            switch draft["schedule"]?.text {
            case "always": schedule = .always
            case "outside": schedule = .outsideWorkingHours
            case "custom":
                guard let start = timestamp(draft["start"]), let end = timestamp(draft["end"]) else { return }
                schedule = .custom(beginTimestamp: start, endTimestamp: end)
            default: return
            }
            let away = TelegramBusinessAwayMessage(shortcutId: shortcutId, recipients: recipients, schedule: schedule, sendWhenOffline: draft["offline"]?.isTruthy == true)
            _ = context.engine.accountData.updateBusinessAwayMessage(awayMessage: away).startStandalone()
        case .greetings:
            guard let period = draft["period"]?.asInt else { return }
            let greeting = TelegramBusinessGreetingMessage(shortcutId: shortcutId, recipients: recipients, inactivityDays: period)
            _ = context.engine.accountData.updateBusinessGreetingMessage(greetingMessage: greeting).startStandalone()
        }
    }

    private static func fields(_ value: Value) -> [String: Value] {
        if case let .record(record) = value { return record.dictionary }
        return [:]
    }

    private static func packedIds(_ ids: [PeerId]) -> Value {
        .list(ids.map { .string(String($0.toInt64())) })
    }

    private static func peerIds(_ value: Value?) -> [PeerId] {
        (value?.asList ?? []).compactMap { Int64($0.text).map(PeerId.init) }
    }

    private static func isCategory(_ id: PeerId) -> Bool {
        id.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace
    }

    private static func timestamp(_ value: Value?) -> Int32? {
        value?.asInt.flatMap(Int32.init(exactly:))
    }
}
