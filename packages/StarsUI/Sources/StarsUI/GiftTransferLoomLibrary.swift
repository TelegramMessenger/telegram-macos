import AppKit
import AppAnalytics
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum GiftTransferLoomLibrary {
    static func make(context: any AccountContextProtocol, window: Window, analyticsContext: AnalyticsContext, gift: StarGift.UniqueGift, reference: StarGiftReference, giftsContext: ProfileGiftsContext, canExportDate: Int32?, transferStars: Int64?, transfer: @escaping (EnginePeer, @escaping () -> Void) -> Void) -> (libraries: LoomLibraries, images: LoomImageSource) {
        let libraries = LoomLibraries([LoomTelegramLibraries.giftTransfer])
        let visibility = HiddenChatsContext.context(for: context.account)
        let destination = (StarsHooks.shared.restrictGiftResaleToStars ? nil : canExportDate).flatMap { _ in
            AppActions.perform(.starsGiftTransferBlockchainOption, context, (window, gift, reference, giftsContext, analyticsContext)) ?? nil
        }
        let iconName = "giftTransfer:destination:" + UUID().uuidString
        let icons = LoomImagePipeline()
        if let icon = destination?.icon.precomposed() {
            icons.register(iconName) { _, _, _, update in
                update(icon, true)
                return nil
            }
        }
        let avatars = LoomPeerAvatars(account: context.account, fallback: icons)
        var listedPeers: Set<PeerId> = []
        var searchPeers: Set<PeerId> = []

        libraries.implementSource("giftTransfer.recipients") { _, _, update in
            let contacts = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true))
            let birthdays = context.account.stateManager.contactBirthdays
            |> map { birthdays in Set(birthdays.filter { $0.value.isToday }.keys) }
            let disposable = combineLatest(queue: .mainQueue(), contacts, birthdays, frequentContacts(context), visibility.visibility)
            .start(next: { contacts, birthdays, frequent, visibility in
                let sortedContacts = contacts.peers.filter {
                    canReceive($0, accountPeerId: context.peerId) && visibility.isVisible($0.id)
                }.sorted {
                    $0._asPeer().displayTitle.localizedStandardCompare($1._asPeer().displayTitle) == .orderedAscending
                }
                let frequentPeers = frequent.0.filter { visibility.isVisible($0.id) }
                let frequentIds = Set(frequentPeers.map(\.id))
                listedPeers = Set(sortedContacts.map(\.id)).union(frequentIds)
                avatars.update((frequentPeers + sortedContacts).map { $0._asPeer() })
                let presences = contacts.presences.merging(frequent.1, uniquingKeysWith: { contact, _ in contact })
                let makeRow: (EnginePeer) -> Value = { peer in row(peer, presence: presences[peer.id], context: context) }
                update(.record([
                    "ready": .bool(true),
                    "birthdays": .list(sortedContacts.filter { birthdays.contains($0.id) }.map(makeRow)),
                    "frequent": .list(frequentPeers.map(makeRow)),
                    "contacts": .list(contactSections(sortedContacts.filter { !frequentIds.contains($0.id) }, makeRow: makeRow)),
                ]))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("giftTransfer.search") { args, _, update in
            let query = args[0].text
            searchPeers = []
            update(searchValue(query, searching: !query.isEmpty))
            guard !query.isEmpty else { return {} }

            let local = context.engine.contacts.searchLocalPeers(query: query.lowercased())
            |> map { peers in peers.compactMap { $0.chatMainPeer } }
            let remote = Signal<([EnginePeer], Bool), NoError>.single(([], false))
            |> then(Signal<Void, NoError>.single(())
                |> delay(0.4, queue: .mainQueue())
                |> mapToSignal { _ in context.engine.contacts.searchRemotePeers(query: query) }
                |> map { local, global in ((local + global).map(\.peer), true) })
            let disposable = (combineLatest(local, remote, visibility.visibility) |> deliverOnMainQueue).start(next: { local, remote, visibility in
                var seen = Set<PeerId>()
                let peers = (local + remote.0).filter {
                    canReceive($0, accountPeerId: context.peerId) && visibility.isVisible($0.id) && seen.insert($0.id).inserted
                }
                searchPeers = seen
                avatars.update(peers.map { $0._asPeer() })
                update(searchValue(query, searching: !remote.1, peers: peers.map { row($0, presence: nil, context: context) }))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("giftTransfer.destination") { _, _, update in
            if let destination, let canExportDate {
                update(.record(["title": .string(destination.title), "icon": .string(iconName), "unlockAt": .int(Int(canExportDate))]))
            }
            return {}
        }
        libraries.implementAction("giftTransfer.openDestination") { _, _ in
            guard let canExportDate, Date().timeIntervalSince1970 >= Double(canExportDate) else { return }
            destination?.action()
        }
        libraries.implementAction("giftTransfer.select") { args, call in
            guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view), screen.hostModal is LoomModalController,
                  let packedId = Int64(args[0].text) else {
                call.send("recipientUnavailable", [])
                return
            }
            let id = PeerId(packedId)
            guard listedPeers.contains(id) || searchPeers.contains(id), visibility.current.isVisible(id),
                  let storedPeer = avatars.peer(id) else {
                call.send("recipientUnavailable", [])
                return
            }
            let peer = EnginePeer(storedPeer)
            guard canReceive(peer, accountPeerId: context.peerId) else {
                call.send("recipientUnavailable", [])
                return
            }

            let recipientContext = analyticsContext.restricting(peerId: id)
            let presentation = recipientContext.beginPresentation()
            guard let confirmation = giftTransferConfirmController(context: context, analyticsContext: recipientContext, gift: gift, peer: peer, transferStars: transferStars, transfer: {
                transfer(peer, { call.send("transferAccepted", []) })
            }) else {
                presentation.end()
                call.send("recipientUnavailable", [])
                return
            }
            confirmation.onDeinit = { presentation.end() }
            screen.pushPage(confirmation, event: "")
        }

        return (libraries, avatars)
    }

    static func modal(analyticsContext: AnalyticsContext) -> (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController {
        { screen, interactions, size in
            screen.analyticsContext = analyticsContext
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            modal.analyticsContext = analyticsContext
            let presentation = analyticsContext.beginPresentation()
            modal.onDeinit = { presentation.end() }
            return modal
        }
    }

    private static func canReceive(_ peer: EnginePeer, accountPeerId: PeerId) -> Bool {
        guard peer.id != accountPeerId, !peer.isDeleted else { return false }
        switch peer {
        case let .user(user):
            return user.botInfo == nil
        case let .channel(channel):
            if case .broadcast = channel.info { return true }
            return false
        default:
            return false
        }
    }

    private static func frequentContacts(_ context: any AccountContextProtocol) -> Signal<([EnginePeer], [PeerId: EnginePeer.Presence]), NoError> {
        context.engine.peers.recentPeers()
        |> map { recent -> [EnginePeer] in
            guard case let .peers(peers) = recent else { return [] }
            return Array(peers.lazy.map(EnginePeer.init).filter {
                guard case .user = $0 else { return false }
                return canReceive($0, accountPeerId: context.peerId)
            }.prefix(15))
        }
        |> mapToSignal { peers in
            context.engine.data.subscribe(EngineDataMap(peers.map { TelegramEngine.EngineData.Item.Peer.Presence(id: $0.id) }))
            |> map { (peers, $0.compactMapValues { $0 }) }
        }
    }

    private static func row(_ peer: EnginePeer, presence: EnginePeer.Presence?, context: any AccountContextProtocol) -> Value {
        let status: String
        let statusColor: String
        if case .user = peer, let presence {
            let (text, _, color) = userPresenceText(presence._asPresence(), timeDifference: context.timeDifference, relativeTo: Int32(Date().timeIntervalSince1970))
            status = text
            statusColor = color == theme.colors.accent ? "accent" : "secondary"
        } else {
            status = peer.addressName.flatMap { $0.isEmpty ? nil : "@" + $0 } ?? ""
            statusColor = "secondary"
        }
        return .record([
            "id": .string(String(peer.id.toInt64())),
            "title": .string(peer._asPeer().displayTitle),
            "status": .string(status),
            "statusColor": .string(statusColor),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
        ])
    }

    private static func contactSections(_ contacts: [EnginePeer], makeRow: (EnginePeer) -> Value) -> [Value] {
        var letters: [String] = []
        var groups: [String: [Value]] = [:]
        var other: [Value] = []
        for peer in contacts {
            let row = makeRow(peer)
            if let first = peer._asPeer().displayTitle.first, first.isLetter {
                let letter = String(first).uppercased()
                if groups[letter] == nil { letters.append(letter) }
                groups[letter, default: []].append(row)
            } else {
                other.append(row)
            }
        }
        if !other.isEmpty {
            letters.append("#")
            groups["#"] = other
        }
        return letters.map { .record(["letter": .string($0), "peers": .list(groups[$0] ?? [])]) }
    }

    private static func searchValue(_ query: String, searching: Bool, peers: [Value] = []) -> Value {
        .record(["query": .string(query), "searching": .bool(searching), "peers": .list(peers)])
    }
}
