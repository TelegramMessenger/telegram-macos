import LoomCore
import LoomTelegram
import Localization
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum CommunityAdminLoomLibrary {
    private enum Role: String {
        case creator
        case admin
        case member

        init(_ participant: ChannelParticipant?) {
            switch participant {
            case .creator:
                self = .creator
            case let .member(_, _, adminInfo, _, _, _) where adminInfo != nil:
                self = .admin
            default:
                self = .member
            }
        }
    }

    private static let permissions: [String: TelegramChatAdminRightsFlags] = [
        "changeInfo": .canChangeInfo,
        "manageLinkedPeers": .canManageLinkedPeers,
        "banUsers": .canBanUsers,
    ]

    static func buttonTitle(for participant: ChannelParticipant?) -> String {
        Role(participant) == .member ? L.communityAdmin.addAdmin : L.communityAdmin.save
    }

    static func make(context: any AccountContextProtocol, communityId: PeerId, adminId: PeerId, initialParticipant: ChannelParticipant?) -> LoomLibraries {
        let editor = Editor(context: context, communityId: communityId, adminId: adminId, participant: initialParticipant)
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("community.adminEditor") { _, _, update in
            update(editor.initialValue)
            return {}
        }
        libraries.implementAction("community.updateAdminRights") { args, call in
            guard let rights = args.first else {
                call.send("adminRightsResult", [.string("CommunityAdmin.ErrorGeneric")])
                return
            }
            editor.update(rights, call: call)
        }
        return libraries
    }

    private final class Editor {
        let context: any AccountContextProtocol
        let communityId: PeerId
        let adminId: PeerId
        let role: Role
        let initialFlags: TelegramChatAdminRightsFlags
        let request = MetaDisposable()

        init(context: any AccountContextProtocol, communityId: PeerId, adminId: PeerId, participant: ChannelParticipant?) {
            self.context = context
            self.communityId = communityId
            self.adminId = adminId
            self.role = Role(participant)
            if case let .member(_, _, adminInfo, _, _, _) = participant, let adminInfo {
                self.initialFlags = adminInfo.rights.rights
            } else {
                self.initialFlags = .allCommunity
            }
        }

        deinit {
            request.dispose()
        }

        var initialValue: Value {
            .record([
                "id": .string(String(adminId.toInt64())),
                "role": .string(role.rawValue),
                "rights": .record(permissions.mapValues { .bool(initialFlags.contains($0)) }),
            ])
        }

        func update(_ value: Value, call: LoomCall) {
            let rights: TelegramChatAdminRights?
            switch value {
            case let .record(edits) where role != .creator:
                var flags = initialFlags
                for (name, flag) in permissions {
                    guard case let .bool(enabled)? = edits[name] else {
                        call.send("adminRightsResult", [.string("CommunityAdmin.ErrorGeneric")])
                        return
                    }
                    if enabled {
                        flags.insert(flag)
                    } else {
                        flags.remove(flag)
                    }
                }
                rights = TelegramChatAdminRights(rights: flags)
            case .null where role == .admin:
                rights = nil
            default:
                call.send("adminRightsResult", [.string("CommunityAdmin.ErrorGeneric")])
                return
            }

            request.set((context.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: communityId, memberId: adminId, adminRights: rights, rank: nil)
                |> deliverOnMainQueue).start(error: { error in
                    call.send("adminRightsResult", [.string(errorKey(error))])
                }, completed: {
                    call.send("adminRightsResult", [.null])
                }))
        }
    }

    private static func errorKey(_ error: UpdateChannelAdminRightsError) -> String {
        switch error {
        case .notMemberCannotInvite:
            return "Channel.Admins.Promote.UnmemberAdminError"
        case .userBlocked:
            return "Group.ErrorAddBlocked"
        case .adminsTooMuch, .generic:
            return "Channel.Admins.AddAdminError"
        case let .addMemberError(error):
            switch error {
            case .notMutualContact:
                return "GroupInfo.AddUserLeftError"
            case .limitExceeded:
                return "Channel.ErrorAddTooMuch"
            case .botDoesntSupportGroups:
                return "Channel.BotDoesntSupportGroups"
            case .tooMuchBots:
                return "Channel.TooMuchBots"
            case .tooMuchJoined:
                return "Invite.ChannelsTooMuch"
            case .restricted:
                return "Group.ErrorAddBlocked"
            case .kicked:
                return "Channel.AddAdminKickedError"
            case .bot, .generic:
                return "Channel.Admins.AddAdminError"
            }
        }
    }
}
