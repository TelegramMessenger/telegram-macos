import Cocoa
import ChatPermissions
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import ShortPeerRow
import AppAnalytics
import LoomCore
import LoomTelegram

enum RestrictedLoomLibrary {
    static func make(
        context: any AccountContextProtocol,
        peerId: PeerId,
        memberId: PeerId,
        initialParticipant: ChannelParticipant?,
        analyticsContext: AnalyticsContext?,
        updated: @escaping (TelegramChatBannedRights) -> Void
    ) -> LoomLibraries {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
            .restricting(peerId: memberId)
            .restricting(peerId: initialParticipant?.peerId ?? memberId)
        let reference = Int32(Date().timeIntervalSince1970)
        let chatKey = PostboxViewKey.peer(peerId: peerId, components: .all)
        let memberKey = PostboxViewKey.peer(peerId: memberId, components: .all)
        let authorKey = initialParticipant?.banInfo.map { PostboxViewKey.peer(peerId: $0.restrictedBy, components: []) }
        var keys = [chatKey, memberKey]
        if let authorKey {
            keys.append(authorKey)
        }

        let libraries = capabilities()
        let images = LoomPeerAvatars(account: context.account)
        var boundResult = false
        libraries.implementSource("restricted.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = images
                screen.analyticsContext = origin
                screen.hostModal?.analyticsContext = origin
                if !boundResult {
                    boundResult = true
                    let existing = screen.onResult
                    screen.onResult = { value in
                        if case let .record(fields) = value,
                           let mask = fields["flags"].flatMap(rawFlags),
                           let seconds = fields["until"]?.asInt, let until = Int32(exactly: seconds) {
                            let presentation = origin.beginPresentation()
                            defer { presentation.end() }
                            updated(TelegramChatBannedRights(flags: mask, untilDate: until))
                        }
                        existing?(value)
                    }
                }
            }
            let snapshots = combineLatest(context.account.postbox.combinedView(keys: keys), appearanceSignal) |> deliverOnMainQueue
            let disposable = snapshots.start(next: { snapshot, _ in
                let chatView = snapshot.views[chatKey] as? PeerView
                let memberView = snapshot.views[memberKey] as? PeerView
                let authorView = authorKey.flatMap { snapshot.views[$0] as? PeerView }
                let member = memberView?.peers[memberId]
                if let member {
                    images.update([member])
                }
                update(record(chat: chatView?.peers[peerId], member: member,
                              presence: memberView?.peerPresences[memberId] as? TelegramUserPresence,
                              participant: initialParticipant, author: authorView.flatMap { $0.peers[$0.peerId] },
                              reference: reference, timeDifference: context.timeDifference))
            })
            return { disposable.dispose() }
        }

        return libraries
    }

    static func capabilities() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.restricted])
        libraries.implement("restricted.isBanned") { args in
            guard let flags = rawFlags(args[0]), let right = rawFlags(args[1]) else { return .bool(false) }
            return .bool(flags.contains(right))
        }
        libraries.implement("restricted.toggle") { args in
            guard let flags = rawFlags(args[0]), let right = rawFlags(args[1]) else { return .null }
            let affected = right.union(groupPermissionDependencies(right))
            return value(args[2].isTruthy ? flags.subtracting(affected) : flags.union(affected))
        }
        libraries.implement("restricted.normalize") { args in
            guard var flags = rawFlags(args[0]), let defaults = rawFlags(args[1]) else { return .null }
            flags.remove(.banReadMessages)
            let related: TelegramChatBannedRightsFlags = [.banSendStickers, .banSendGames, .banSendInline]
            flags = flags.contains(.banSendGifs) ? flags.union(related) : flags.subtracting(related)
            return .record(["completed": value(flags), "effective": value(flags.union(defaults))])
        }
        libraries.implement("restricted.interval") { args in
            let (unit, count) = TimeIntervalUnit.components(for: args[0].asInt ?? 0)
            return .record(["unit": .string(unit.rawValue), "count": .int(count)])
        }
        return libraries
    }

    static func record(
        chat: Peer?,
        member: Peer?,
        presence: TelegramUserPresence?,
        participant: ChannelParticipant?,
        author: Peer?,
        reference: Int32,
        timeDifference: TimeInterval
    ) -> Value {
        guard let chat, let member else { return .record(["available": .bool(false)]) }
        let channel = chat as? TelegramChannel
        guard let defaults = (channel?.defaultBannedRights ?? (chat as? TelegramGroup)?.defaultBannedRights)?.flags else { return .record(["available": .bool(false)]) }

        let banInfo = participant?.banInfo
        let submitUnedited: Bool
        if case .member? = participant {
            submitUnedited = banInfo == nil
        } else {
            submitUnedited = participant == nil && channel != nil
        }

        let attribution: Value
        if let banInfo, let author {
            attribution = .record([
                "author": .string(author.displayTitle),
                "date": .string(stringForRelativeSymbolicTimestamp(relativeTimestamp: banInfo.timestamp, relativeTo: reference)),
            ])
        } else {
            attribution = .null
        }

        let status = presence.map {
            userPresenceText($0, timeDifference: timeDifference, relativeTo: Int32(Date().timeIntervalSince1970))
        }
        func rightRecord(_ right: TelegramChatBannedRightsFlags) -> Value {
            .record([
                "id": .string("right_\(right.rawValue)"),
                "kind": .string(groupPermissionName(right)),
                "mask": value(right),
                "enabled": .bool(!defaults.contains(right)),
                "media": .bool(right == .banSendMedia),
            ])
        }

        return .record([
            "available": .bool(true),
            "member": .record([
                "title": .string(member.displayTitle),
                "avatar": .string(LoomPeerAvatars.name(member.id)),
                "presence": status.map { .string($0.0) } ?? .null,
                "isBot": .bool(member.isBot),
                "statusColor": .string(status?.1 == true ? "accent" : "secondary"),
            ]),
            "rights": .list(allGroupPermissionList(peer: chat).map { rightRecord($0.0) }),
            "mediaRights": .list(banSendMediaSubList().map { rightRecord($0.0) }),
            "defaults": value(defaults),
            "initialFlags": value(banInfo?.rights.flags ?? defaults),
            "initialUntil": .int(Int(banInfo?.rights.untilDate ?? Int32.max)),
            "hasException": .bool(banInfo != nil),
            "submitUnedited": .bool(submitUnedited),
            "reference": .int(Int(reference)),
            "attribution": attribution,
            "isGroup": .bool(chat.isSupergroup || chat.isGroup),
        ])
    }

    private static func rawFlags(_ value: Value) -> TelegramChatBannedRightsFlags? {
        value.asInt.flatMap { Int32(exactly: $0) }.map(TelegramChatBannedRightsFlags.init(rawValue:))
    }

    private static func value(_ flags: TelegramChatBannedRightsFlags) -> Value {
        .int(Int(flags.rawValue))
    }
}
