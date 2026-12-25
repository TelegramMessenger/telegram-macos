#if canImport(AppKit)
import AppKit
import LoomAppKit
#endif
import ColorPalette
import FeatureNavigation
import Foundation
import Postbox
import RepliesPeerIds
import FoundationUtils; import Colors
import LoomUI
import TelegramCore
import TelegramIconsTheme
import TelegramTheme
import TelegramUtils
import ThemeSettings
import XCTest
@testable import GroupCallScreenUI

enum GroupCallInvitationScenarios {
    static let installTheme: Void = {
#if canImport(AppKit)
        _ = NSApplication.shared
        let pixel = LoomRaster.image(in: NSSize(width: 4, height: 4).bounds, scale: System.backingScale, flipped: true, space: deviceColorSpace, draw: { _ in })!
        let image = LoomImage(NSImage(cgImage: pixel, size: NSSize(width: 4, height: 4)))
#else
        let image = LoomImage(size: CGSize(width: 4, height: 4))
#endif
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in image },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func id(_ value: Int64) -> PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(value)) }
    static let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(50))
    static let hidden: Set<PeerId> = [id(60), id(61), id(62)]

    static func user(_ value: Int64, _ name: String, bot: Bool = false) -> Peer {
        user(id(value), name, bot: bot)
    }

    private static func user(_ id: PeerId, _ name: String, bot: Bool = false) -> Peer {
        TelegramUser(id: id, accessHash: nil, firstName: name, lastName: nil, username: "name\(id.id._internalGetInt64Value())", phone: nil, photo: [], botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private static func person(_ peer: Peer, seen: Int32? = nil) -> GroupCallInvitationPerson {
        GroupCallInvitationPerson(peer: peer, presence: seen.map { TelegramUserPresence(status: .present(until: $0), lastActivity: 0) })
    }

    static var group: Peer {
        TelegramGroup(id: groupId, title: "Group", photo: [], participantCount: 3, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
    }

    static func rights(_ change: (inout GroupCallInvitationRights) -> Void) -> GroupCallInvitationRights {
        var rights = GroupCallInvitationRights()
        rights.hasPeer = true
        change(&rights)
        return rights
    }

    static let rightSets: [(name: String, rights: GroupCallInvitationRights)] = [
        ("no peer", GroupCallInvitationRights()),
        ("no rights", rights { _ in }),
        ("add", rights { $0.canAddMembers = true }),
        ("links", rights { $0.canMakeVoiceChat = true; $0.managesLinks = true }),
        ("public links", rights { $0.canMakeVoiceChat = true; $0.managesLinks = true; $0.hasAddress = true }),
        ("public supergroup", rights { $0.canAddMembers = true; $0.canMakeVoiceChat = true; $0.managesLinks = true; $0.hasAddress = true; $0.isSupergroup = true }),
        ("unmuted supergroup", rights { $0.canAddMembers = true; $0.canMakeVoiceChat = true; $0.managesLinks = true; $0.hasAddress = true; $0.isSupergroup = true; $0.unmutedForAll = true }),
        ("unmuted channel", rights { $0.canAddMembers = true; $0.canMakeVoiceChat = true; $0.managesLinks = true; $0.hasAddress = true; $0.unmutedForAll = true }),
        ("links without voice rights", rights { $0.managesLinks = true; $0.hasAddress = true }),
    ]

    static var all: [(name: String, facts: GroupCallInvitationFacts)] {
        var out: [(String, GroupCallInvitationFacts)] = []
        let members = [person(user(10, "Member"), seen: 1), person(user(11, "Member Bot", bot: true)), person(user(12, "Member In Call")), person(user(13, "Member Invited"), seen: 2), person(user(62, "Hidden Member"))]
        let contacts = [person(user(20, "Contact"), seen: 3), person(user(10, "Member"), seen: 1), person(user(22, "Contact Bot", bot: true)), person(user(23, "Contact In Call")), person(user(24, "Contact Invited")), person(user(60, "Hidden Contact")), person(user(11, "Member Bot", bot: true))]
        let replies = person(user(RepliesPeerIds.current, "Replies"))
        let chats = [person(user(20, "Contact")), person(group), person(user(22, "Contact Bot", bot: true)), replies, person(user(23, "Contact In Call")), person(user(24, "Contact Invited")), person(user(60, "Hidden Contact"))]
        let found = [person(user(30, "Global")), person(user(31, "Global Bot", bot: true)), person(group), person(user(20, "Contact")), person(user(34, "Twice")), person(user(34, "Twice")), person(user(10, "Member")), person(user(35, "Global Invited")), person(user(36, "Global In Call")), person(user(61, "Hidden Global"))]
        let inCall: Set<PeerId> = [id(12), id(23), id(36)]
        let invited: Set<PeerId> = [id(13), id(24), id(35)]
        for (name, rights) in rightSets {
            for request in ["", "an"] {
                let query = request.isEmpty ? "all" : "search"
                var add = GroupCallInvitationFacts(kind: .add, request: request, members: members, people: contacts, global: request.isEmpty ? [] : found, inCall: inCall, invited: invited)
                add.canAddMembers = rights.canAddMembers
                add.rights = rights
                out.append(("add, \(name), \(query)", add))
                for isConference in [false, true] {
                    var invite = GroupCallInvitationFacts(kind: .invite, isConference: isConference, request: request, people: request.isEmpty ? chats : [], global: request.isEmpty ? [] : found, inCall: inCall, invited: invited)
                    invite.rights = rights
                    out.append(("\(isConference ? "conference" : "invite"), \(name), \(query)", invite))
                }
            }
        }
        var lost = GroupCallInvitationFacts(kind: .add, members: members, people: contacts, inCall: inCall, invited: invited)
        lost.rights = rights { $0.canAddMembers = true }
        out.append(("add, the right was taken away while open", lost))
        for request in ["", "nobody"] {
            for kind in [GroupCallInvitationFacts.Kind.add, .invite] {
                var empty = GroupCallInvitationFacts(kind: kind, request: request)
                empty.rights = rights { $0.managesLinks = request.isEmpty; $0.canMakeVoiceChat = request.isEmpty }
                out.append(("\(kind) without people, \(request)", empty))
                empty.rights = GroupCallInvitationRights()
                out.append(("\(kind) without people and links, \(request)", empty))
            }
        }
        return out
    }

    static let visibility = FeatureHiddenChatsVisibility(hiddenPeerIds: hidden, privatePeerIds: nil)

    static var fixture: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<2 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("fixtures/call-invitation.json")
    }
}
