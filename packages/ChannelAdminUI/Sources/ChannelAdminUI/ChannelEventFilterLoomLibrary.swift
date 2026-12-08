import Cocoa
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

enum ChannelEventFilterLoomLibrary {
    static func make(context: any AccountContextProtocol, isChannel: Bool, admins: [RenderedChannelParticipant]) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.recentActions])
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        libraries.implementSource("recentActions.admins") { _, _, update in
            let antiSpamBot: Signal<Peer?, NoError>
            if let id = AntiSpamBotConfiguration.with(appConfiguration: context.appConfiguration).antiSpamBotId {
                antiSpamBot = .single(nil) |> then(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> map { peer in
                    guard case let .user(user)? = peer else { return nil }
                    return user
                })
            } else {
                antiSpamBot = .single(nil)
            }
            let disposable = (antiSpamBot |> deliverOnMainQueue).start(next: { bot in
                avatars.update(bot.map { [$0] } ?? admins.map { $0.peer._asPeer() })
                update(model(isChannel: isChannel, admins: admins, antiSpamBot: bot))
            })
            return { disposable.dispose() }
        }
        return (libraries, avatars)
    }

    private static func model(isChannel: Bool, admins: [RenderedChannelParticipant], antiSpamBot: Peer?) -> Value {
        let records = admins.map { admin -> Value in
            let role: String
            switch admin.participant {
            case .creator: role = "creator"
            case .member: role = "member"
            }
            return record(admin.peer._asPeer(), role: role)
        }
        return .record([
            "ready": .bool(true),
            "channel": .bool(isChannel),
            "admins": .list(records),
            "antiSpamBot": antiSpamBot.map { record($0, role: "member") } ?? .null,
        ])
    }

    private static func record(_ peer: Peer, role: String) -> Value {
        .record([
            "id": .string(String(peer.id.toInt64())),
            "title": .string(peer.displayTitle),
            "role": .string(role),
        ])
    }

    static func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        let resolver = base.resolver
        return LoomUIEnvironment(overrides: resolver.directory, signer: resolver.signer, requireSignatures: resolver.requireSignatures, overrideTrust: resolver.overrideTrust) {
            var context = base.refresh()
            let fallback = context.theme.images
            var images: [String: CGImage] = [:]
            context.theme.images = { name in
                guard name.hasPrefix("channelEventFilter.count:") else { return fallback?(name) }
                if let image = images[name] { return image }
                let parts = name.split(separator: ":")
                guard parts.count == 3 else { return nil }
                let counts = parts[1].split(separator: "/").compactMap { Int($0) }
                guard counts.count == 2, (0...4).contains(counts[0]), (2...4).contains(counts[1]), counts[0] <= counts[1] else { return nil }
                let original = generateAfterMedia("\(counts[0])/\(counts[1])", revealed: parts[2] == "up")
                let space = CGColorSpace(name: CGColorSpace.sRGB)!
                guard let drawing = CGContext(data: nil, width: original.width, height: original.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return original }
                drawing.translateBy(x: 0, y: CGFloat(original.height))
                drawing.scaleBy(x: 1, y: -1)
                drawing.draw(original, in: CGRect(x: 0, y: 0, width: original.width, height: original.height))
                let image = drawing.makeImage()
                if images.count < 40 { images[name] = image }
                return image
            }
            return context
        }
    }

    static func result(_ value: Value, isChannel: Bool, updated: (ChannelEventFilterState) -> Void) {
        guard case let .record(record) = value else { return }
        updated(ChannelEventFilterState(record: record, isChannel: isChannel))
    }
}

struct ChannelEventFilterState : Equatable {
    fileprivate var allAdmins:Set<PeerId> = Set()
    fileprivate var admins: Set<PeerId> = Set()
    fileprivate var events: Set<FilterEvents> = FilterEvents.all

    fileprivate var revealed: Set<FilterParentEvent> = Set()
    fileprivate var isChannel: Bool = false
    fileprivate var adminsRevealed: Bool = false

    init() {}

    init(record: LoomRecord, isChannel: Bool) {
        self.isChannel = isChannel
        events = Set((record["events"]?.asList ?? []).compactMap { FilterEvents(rawValue: $0.text) })
        admins = Self.peerIds(record["excludedAdmins"])
        allAdmins = Self.peerIds(record["allAdmins"])
        let expanded = (record["expanded"]?.asList ?? []).map(\.text)
        revealed = Set(expanded.compactMap(FilterParentEvent.init(rawValue:)))
        adminsRevealed = expanded.contains("admins")
    }

    var loomState: [String: Value] {
        [
            "events": .list(events.map(\.rawValue).sorted().map(Value.string)),
            "excludedAdmins": .list(admins.map { $0.toInt64() }.sorted().map { .string(String($0)) }),
            "expanded": .list((revealed.map(\.rawValue).sorted() + (adminsRevealed ? ["admins"] : [])).map(Value.string)),
        ]
    }

    var loomSelection: Value {
        var selection = loomState
        selection["allAdmins"] = .list(allAdmins.map { $0.toInt64() }.sorted().map { .string(String($0)) })
        selection["full"] = .bool(isFull)
        return .record(selection)
    }

    private static func peerIds(_ value: Value?) -> Set<PeerId> {
        Set((value?.asList ?? []).compactMap { Int64($0.text).map { PeerId($0) } })
    }

    var isFull: Bool {
        return self.events == FilterEvents.all
    }

    var selectedFlags:AdminLogEventsFlags {
        let events = self.events
        var flags: AdminLogEventsFlags = []

        let all:[FilterEvents] = [FilterParentEvent.membersAndAdmins, FilterParentEvent.messages, FilterParentEvent.settings].reduce([], { current, value in
            var current = current
            current.append(contentsOf: value.sublist(isChannel))
            return current
        })

        for event in events {
            if all.contains(event) {
                flags.insert(event.flags)
            }
        }
        return events.isEmpty ? AdminLogEventsFlags.flags : flags
    }
    var selectedAdmins:[PeerId]? {
        if admins.isEmpty {
            return nil
        } else {
            return Array(allAdmins.subtracting(admins))
        }
    }

    var isEmpty: Bool {
        return admins.isEmpty && events.isEmpty
    }
}


private enum FilterParentEvent: String {
    case membersAndAdmins = "members"
    case settings
    case messages

    func sublist(_ isChannel: Bool) -> [FilterEvents] {
        switch self {
        case .membersAndAdmins:
            if isChannel {
                return [.newAdmins, .newMembers, .leavingMembers]
            } else {
                return [.restrictions, .newAdmins, .newMembers, .leavingMembers]
            }
        case .settings:
            if isChannel {
                return [.groupInfo, .voiceChats]
            } else {
                return [.groupInfo, .invites, .voiceChats]
            }
        case .messages:
            return [.deletedMessages, .editedMessages, .pinnedMessages]
        }
    }
}

private enum FilterEvents: String, CaseIterable {
    case restrictions
    case newMembers
    case newAdmins
    case groupInfo
    case deletedMessages
    case editedMessages
    case voiceChats
    case sendMessages
    case pinnedMessages
    case leavingMembers
    case invites
    var flags:AdminLogEventsFlags {
        switch self {
        case .newMembers:
            return [.join, .unban]
        case .newAdmins:
            return [.promote]
        case .leavingMembers:
            return  [.leave, .kick]
        case .restrictions:
            return [.unban, .ban]
        case .groupInfo:
            return [.info, .settings]
        case .pinnedMessages:
            return [.pinnedMessages]
        case .editedMessages:
            return [.editMessages]
        case .deletedMessages:
            return [.deleteMessages]
        case .voiceChats:
            return [.calls]
        case .invites:
            return [.invites]
        case .sendMessages:
            return [.sendMessages]
        }
    }

    static let all = Set(allCases)
}
