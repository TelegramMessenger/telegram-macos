import Cocoa
import FoundationUtils
import AvatarUI
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum ContactsListLoomLibrary {
    struct Screen {
        let libraries: LoomLibraries
        let images: LoomPeerAvatars
    }

    struct Contact {
        let peer: Peer
        let presence: TelegramUserPresence?

        var id: String { String(peer.id.toInt64()) }
    }

    private final class VisibleContacts {
        var peers: [String: Peer] = [:]
    }

    static func installDropTargets(on screen: LoomScreenController) {
        guard let view = screen.loomView, let avatars = screen.images as? LoomPeerAvatars else { return }
        view.peerDropTargets = { [weak view] point in
            view?.chatListDropTarget(atWindowPoint: point) { id in
                guard let peerId = Int64(id), let peer = avatars.peer(PeerId(peerId)) else { return nil }
                return .peer(peer)
            }
        }
    }

    static func make(context: any AccountContextProtocol, sort: Signal<PeerListState.ContactsSort, NoError>, navigation: @escaping () -> NavigationViewController?) -> Screen {
        let images = LoomPeerAvatars(account: context.account)
        let libraries = LoomLibraries([LoomTelegramLibraries.contactsList])
        let visible = VisibleContacts()

        libraries.implementSource("contactsList.rows") { args, _, update in
            guard args[0].isTruthy else { return {} }
            let contacts = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true))
            let owner = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
            let visibility = HiddenChatsContext.context(for: context.account).visibility
            let rows = combineLatest(queue: prepareQueue, contacts, owner, sort, appearanceSignal, visibility)
            |> map { list, owner, sort, _, visibility -> ([Contact], Value) in
                var seen: Set<PeerId> = [context.peerId]
                let contacts: [Contact] = owner == nil ? [] : list.peers.compactMap { item in
                    let peer = item._asPeer()
                    guard visibility.isVisible(peer.id), seen.insert(peer.id).inserted else { return nil }
                    return Contact(peer: peer, presence: list.presences[peer.id]?._asPresence() as? TelegramUserPresence)
                }
                let sorted = ordered(contacts, by: sort)
                return (sorted, record(sorted, timeDifference: context.timeDifference))
            }
            |> deliverOnMainQueue
            let disposable = rows.start(next: { contacts, value in
                visible.peers = Dictionary(uniqueKeysWithValues: contacts.map { ($0.id, $0.peer) })
                images.update(contacts.map(\.peer))
                update(value)
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("contactsList.selection") { _, call, update in
            var revision = 0
            if case let .record(current) = call.current {
                revision = current["revision"]?.asInt ?? 0
            }
            let disposable = (context.globalPeerHandler.get() |> deliverOnMainQueue).start(next: { location in
                revision &+= 1
                switch location {
                case let .peer(id):
                    update(.record(["revision": .int(revision), "thread": .bool(false), "peer": .string(String(id.toInt64()))]))
                case .thread:
                    update(.record(["revision": .int(revision), "thread": .bool(true), "peer": .null]))
                case nil:
                    update(.record(["revision": .int(revision), "thread": .bool(false), "peer": .null]))
                }
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("contactsList.validate") { args, call in
            for id in args[0].asList ?? [] {
                guard let peer = visible.peers[id.text] else { continue }
                if let action = navigation()?.modalAction {
                    guard action.isInvokable(for: peer) else {
                        action.alertError(for: peer, with: context.window)
                        continue
                    }
                    action.afterInvoke()
                }
                call.send(args[1].text, [id, args[2]])
                return
            }
        }
        libraries.implementAction("contactsList.refreshSelection") { _, _ in
            _ = (context.globalPeerHandler.get() |> take(1)).start(next: { location in
                context.globalPeerHandler.set(.single(location))
            })
        }
        libraries.implementAction("contactsList.reselect") { _, _ in
            let navigation = context.bindings.rootNavigation()
            if let action = navigation.modalAction {
                navigation.controller.invokeNavigation(action: action)
            }
        }
        return Screen(libraries: libraries, images: images)
    }

    static func ordered(_ contacts: [Contact], by sort: PeerListState.ContactsSort) -> [Contact] {
        switch sort {
        case .lastSeen:
            return contacts.sorted { lhs, rhs in
                switch (lhs.presence?.status, rhs.presence?.status) {
                case let (left?, right?):
                    if left < right { return false }
                    if left > right { return true }
                case (_?, nil): return true
                case (nil, _?): return false
                default: break
                }
                return lhs.peer.id < rhs.peer.id
            }
        case .name:
            return contacts.map { contact in
                let title = contact.peer.displayTitle.trimmed
                return (contact: contact, title: title, hasLetters: title.rangeOfCharacter(from: .letters) != nil)
            }.sorted { lhs, rhs in
                if lhs.hasLetters != rhs.hasLetters {
                    return lhs.hasLetters
                }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }.map(\.contact)
        }
    }

    private static func presenceFields(_ presence: TelegramUserPresence?, timeDifference: TimeInterval, now: Int32) -> (kind: Value, time: Value, formattedDate: Value) {
        guard let presence else { return (.null, .null, .null) }
        switch presence.status {
        case .none:
            return (.string("offline"), .null, .null)
        case let .present(until):
            let localTime = Int32(min(Int(until) - Int(timeDifference), Int(Int32.max)))
            let formattedDate: Value
            if Int(now) - Int(localTime) >= 3600 {
                formattedDate = .string(userPresenceText(presence, timeDifference: timeDifference, relativeTo: now).0)
            } else {
                formattedDate = .null
            }
            return (.string("present"), .int(Int(localTime)), formattedDate)
        case .recently:
            let activeUntil = Int32(clamping: Int64(presence.lastActivity) - Int64(timeDifference) + 30)
            return (.string("recently"), .int(Int(activeUntil)), .null)
        case .lastWeek:
            return (.string("lastWeek"), .null, .null)
        case .lastMonth:
            return (.string("lastMonth"), .null, .null)
        }
    }

    private static let contactShape = LoomShape.of(sorted: [
        "avatar", "formattedDate", "hasEmojiStatus", "hasVerificationIcon", "id", "isFake",
        "isPremium", "isScam", "isVerified", "presence", "presenceTime", "title",
    ])

    static func record(_ contacts: [Contact], timeDifference: TimeInterval, now: Int32 = Int32(Date().timeIntervalSince1970)) -> Value {
        let items: [Value] = contacts.map { contact in
            let peer = contact.peer
            let presence = presenceFields(contact.presence, timeDifference: timeDifference, now: now)
            return .record(LoomRecord(shape: contactShape, values: [
                .string(LoomPeerAvatars.name(peer.id)), presence.formattedDate,
                .bool(peer.emojiStatus != nil), .bool(peer.verificationIconFileId != nil),
                .string(contact.id), .bool(peer.isFake), .bool(peer.isPremium), .bool(peer.isScam),
                .bool(peer.isVerified), presence.kind, presence.time, .string(peer.displayTitle),
            ]))
        }
        return .record([
            "ready": .bool(true),
            "items": .list(items),
            "now": .int(Int(now)),
            "offlineAccent": .bool(theme.colors.grayText == theme.colors.accent),
        ])
    }
}
