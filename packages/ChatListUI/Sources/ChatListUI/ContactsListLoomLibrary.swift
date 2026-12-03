import Cocoa
import FoundationUtils
import AvatarUI
import HiddenChats
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import Postbox
import PremiumStatusUI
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

        libraries.implementSource("contactsList.selection") { _, _, update in
            let disposable = (context.globalPeerHandler.get() |> deliverOnMainQueue).start(next: { location in
                switch location {
                case let .peer(id): update(.string(String(id.toInt64())))
                case .thread: break
                case nil: update(.string(""))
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

    static func status(_ presence: TelegramUserPresence?, timeDifference: TimeInterval, now: Int32) -> (String, NSColor) {
        guard let presence else { return (L.peer.statusRecently, theme.colors.grayText) }
        let (text, _, color) = userPresenceText(presence, timeDifference: timeDifference, relativeTo: now)
        return (text, color)
    }

    static func record(_ contacts: [Contact], timeDifference: TimeInterval, now: Int32 = Int32(Date().timeIntervalSince1970)) -> Value {
        let items: [Value] = contacts.map { contact in
            let peer = contact.peer
            let (text, color) = status(contact.presence, timeDifference: timeDifference, now: now)
            let mark = "peerStatus:\(contact.id)"
            let markSize = PremiumStatusControl.controlSize(peer, false, left: false)
            return .record([
                "id": .string(contact.id),
                "title": .string(peer.displayTitle),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "status": .string(text),
                "statusColor": .string(color == theme.colors.accent ? "accent" : "secondary"),
                "mark": .string(markSize == nil ? "" : mark),
                "markWidth": .int(Int(markSize?.width ?? 16)),
                "leftMark": .string(PremiumStatusControl.hasControl(peer, left: true) ? "\(mark):left" : ""),
                "trust": .string(PremiumStatusControl.accessibilityTrustLabel(peer) ?? ""),
            ])
        }
        return .record(["ready": .bool(true), "items": .list(items)])
    }
}
