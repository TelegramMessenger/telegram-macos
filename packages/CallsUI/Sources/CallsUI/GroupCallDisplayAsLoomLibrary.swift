import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import ShortPeerRow
import LoomCore
import LoomTelegram
import LoomUI

public enum GroupCallDisplayAsLoomLibrary {
    public static func implementSchedule(_ libraries: LoomLibraries, context: (any AccountContextProtocol)?) {
        GroupCallUIHooks.shared.implementDateSelectorFunctions(libraries, context, 7, false)
    }

    public static func defaultScheduleDate(now: Date = Date()) -> Int {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.hour, .day, .year, .month], from: now)
        components.hour = (components.hour ?? 0) + 2
        let date = calendar.date(from: components) ?? now.addingTimeInterval(7200)
        return Int(date.timeIntervalSince1970)
    }

    public static func initialState(context: any AccountContextProtocol, canBeScheduled: Bool) -> [String: Value] {
        return [
            "canBeScheduled": .bool(canBeScheduled),
            "selected": .string(String(context.peerId.toInt64())),
            "scheduleDate": .int(defaultScheduleDate()),
        ]
    }

    static func peerRecord(_ peer: Peer, subscribers: Int32?) -> Value {
        let title: String?
        switch peer {
        case let peer as TelegramChannel:
            title = peer.title
        case let peer as TelegramGroup:
            title = peer.title
        case let peer as TelegramCommunity:
            title = peer.title
        case let peer as TelegramFilterCategory:
            title = peer.displayTitle
        case let peer as TelegramStoryRepostPeerObject:
            title = peer.displayTitle ?? ""
        default:
            title = nil
        }
        let user: Value = (peer as? TelegramUser).map { user in
            .record([
                "firstName": user.firstName.map(Value.string) ?? .null,
                "lastName": user.lastName.map(Value.string) ?? .null,
                "phone": user.phone.map(Value.string) ?? .null,
                "anonymous": .bool(user.id.isAnonymousSavedMessages),
            ])
        } ?? .null
        return .record([
            "id": .string(String(peer.id.toInt64())),
            "title": title.map(Value.string) ?? .null,
            "user": user,
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "isChannel": .bool(peer.isChannel),
            "isGroup": .bool(peer.isGroup),
            "isSupergroup": .bool(peer.isSupergroup),
            "subscribers": subscribers.map { .int(Int($0)) } ?? .null,
            "isScam": .bool(peer.isScam),
            "isFake": .bool(peer.isFake),
            "isVerified": .bool(peer.isVerified),
            "verificationIcon": peer.verificationIconFileId.map { .int(Int($0)) } ?? .null,
            "isStoryRepost": .bool(peer is TelegramStoryRepostPeerObject),
        ])
    }

    public static func make(context: any AccountContextProtocol, peerId: PeerId, list: [FoundPeer], completion: @escaping (PeerId, Date?, Bool) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.calls, LoomTelegramLibraries.dateSelector])
        implementSchedule(libraries, context: context)
        libraries.implementSource("calls.displayAs") { _, call, update in
            let avatars: LoomPeerAvatars? = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }.map { screen in
                if let existing = screen.images as? LoomPeerAvatars { return existing }
                let created = LoomPeerAvatars(account: context.account, fallback: screen.images)
                screen.images = created
                return created
            }
            let available: Signal<[FoundPeer], NoError> = .single(list) |> then(context.engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: peerId))
            let selfPeer = context.engine.loadDisplayAsPeer(context.peerId)
            let targetPeer = context.engine.loadDisplayAsPeer(peerId)
            let disposable = (combineLatest(available, selfPeer, targetPeer) |> deliverOnMainQueue).start(next: { [weak avatars] peers, accountPeer, chatPeer in
                avatars?.update([accountPeer] + peers.map { $0.peer._asPeer() })
                update(.record([
                    "ready": .bool(true),
                    "isGroup": .bool(chatPeer.isGroup),
                    "isSupergroup": .bool(chatPeer.isSupergroup),
                    "account": peerRecord(accountPeer, subscribers: nil),
                    "peers": .list(peers.map { peerRecord($0.peer._asPeer(), subscribers: $0.subscribers) }),
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("calls.startRTMP") { args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            let scheduleDate = args[1].asDouble.map { Date(timeIntervalSince1970: $0) }
            let opened = LoomScreens.open("calls.rtmpstart", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], presentation: .modal, onResult: { result in
                guard result == .bool(true) else { return }
                completion(peerId, scheduleDate, true)
            }) != nil
            if !event.isEmpty {
                call.send(event, [.bool(opened)])
            }
        }
        return libraries
    }
}
