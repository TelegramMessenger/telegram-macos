import Cocoa
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import TelegramTheme
import FeatureNavigation
import InputDataUI
import AppAnalytics
import Localization
import LoomCore
import LoomTelegram

public enum ChannelAdminLoomLibrary {
    static let rights: [(String, TelegramChatAdminRightsFlags)] = [
        ("changeInfo", .canChangeInfo),
        ("postMessages", .canPostMessages),
        ("editMessages", .canEditMessages),
        ("deleteMessages", .canDeleteMessages),
        ("banUsers", .canBanUsers),
        ("inviteUsers", .canInviteUsers),
        ("pinMessages", .canPinMessages),
        ("addAdmins", .canAddAdmins),
        ("anonymous", .canBeAnonymous),
        ("manageCalls", .canManageCalls),
        ("manageTopics", .canManageTopics),
        ("postStories", .canPostStories),
        ("editStories", .canEditStories),
        ("deleteStories", .canDeleteStories),
        ("manageDirect", .canManageDirect),
        ("manageRanks", .canManageRanks),
        ("manageLinkedPeers", .canManageLinkedPeers),
        ("manageWelcomeMessages", .canManageWelcomeMessages),
    ]

    static func names(_ flags: TelegramChatAdminRightsFlags?) -> Value {
        guard let flags else { return .null }
        return .list(rights.filter { flags.contains($0.1) }.map { .string($0.0) })
    }

    static func flags(_ value: Value) -> TelegramChatAdminRightsFlags? {
        guard let list = value.asList else { return nil }
        let names = Set(list.map(\.text))
        var flags = TelegramChatAdminRightsFlags()
        for (name, flag) in rights where names.contains(name) {
            flags.insert(flag)
        }
        return flags
    }

    public static func analytics(context: any AccountContextProtocol, peerId: PeerId, adminId: PeerId, initialParticipant: ChannelParticipant?, inherited: AnalyticsContext?) -> AnalyticsContext {
        Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: inherited ?? Analytics.shared.unresolvedContext()).restricting(peerId: adminId).restricting(peerId: initialParticipant?.peerId ?? adminId)
    }

    public static func state(context: any AccountContextProtocol, initialParticipant: ChannelParticipant?) -> [String: Value] {
        var participant: [String: Value] = ["kind": .string("none"), "admin": .bool(false), "rights": .null, "editable": .bool(false)]
        switch initialParticipant {
        case let .creator(_, info, _):
            participant = ["kind": .string("creator"), "admin": .bool(info != nil), "rights": names(info?.rights.rights), "editable": .bool(false)]
        case let .member(_, _, adminInfo, _, _, _):
            let editable = adminInfo.map { $0.canBeEditedByAccountPeer || $0.promotedBy == context.account.peerId } ?? false
            participant = ["kind": .string("member"), "admin": .bool(adminInfo != nil), "rights": names(adminInfo?.rights.rights), "editable": .bool(editable)]
        case nil:
            break
        }
        let rank: Value = initialParticipant?.rank.map { .string($0) } ?? .null
        return ["participant": .record(participant), "rank": rank, "initialRank": rank, "rankText": .string(initialParticipant?.rank ?? "")]
    }

    public static func make(context: any AccountContextProtocol, peerId: PeerId, adminId: PeerId, initialParticipant: ChannelParticipant? = nil, origin: AnalyticsContext, updated: @escaping (TelegramChatAdminRights?) -> Void, upgradedToSupergroup: @escaping (PeerId, @escaping () -> Void) -> Void) -> LoomLibraries {
        let store = ChannelAdminLoomStore(context: context, peerId: peerId, adminId: adminId, updated: { rights in
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            updated(rights)
        }, upgradedToSupergroup: { peerId, completion in
            let target = origin.restricting(peerId: peerId)
            let presentation = target.beginPresentation()
            defer { presentation.end() }
            upgradedToSupergroup(peerId) {
                let presentation = target.beginPresentation()
                defer { presentation.end() }
                completion()
            }
        })
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        var appliedInitialState = false
        func reply(_ call: LoomCall, _ event: String) -> (String) -> Void {
            return { code in
                if !event.isEmpty { call.send(event, [.string(code)]) }
            }
        }
        libraries.implementSource("channelAdmin.info") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.analyticsContext = origin
                (screen.hostModal as? LoomModalController)?.analyticsContext = origin
                if !appliedInitialState, let initialParticipant {
                    appliedInitialState = true
                    for (key, value) in ChannelAdminLoomLibrary.state(context: context, initialParticipant: initialParticipant) {
                        screen.set(key, value)
                    }
                }
            }
            return store.subscribe(update)
        }
        libraries.implementAction("channelAdmin.update") { args, call in
            guard args.count == 4 else { return }
            store.update(flags(args[1]), rank: args[2].asString, guardBot: args[3].isTruthy, reply: reply(call, args[0].text))
        }
        libraries.implementAction("channelAdmin.addMember") { args, call in
            guard args.count == 1 else { return }
            store.addMember(reply: reply(call, args[0].text))
        }
        libraries.implementAction("channelAdmin.joinRequests") { args, call in
            guard args.count == 2 else { return }
            store.joinRequests(args[1].isTruthy, reply: reply(call, args[0].text))
        }
        libraries.implementAction("channelAdmin.addGroupAdmin") { args, call in
            guard args.count == 1 else { return }
            store.addGroupAdmin(reply: reply(call, args[0].text))
        }
        libraries.implementAction("channelAdmin.removeGroupAdmin") { args, call in
            guard args.count == 1 else { return }
            store.removeGroupAdmin(reply: reply(call, args[0].text))
        }
        libraries.implementAction("channelAdmin.upgrade") { args, call in
            guard args.count == 4 else { return }
            store.upgrade(flags(args[1]) ?? [], rank: args[2].asString, guardBot: args[3].isTruthy, reply: reply(call, args[0].text))
        }
        libraries.implementAction("channelAdmin.checkTransfer") { args, call in
            guard args.count == 1 else { return }
            store.checkTransfer(reply: reply(call, args[0].text))
        }
        libraries.implementAction("channelAdmin.upgradeForTransfer") { args, call in
            guard args.count == 1 else { return }
            store.upgradeForTransfer(reply: reply(call, args[0].text))
        }
        libraries.implementAction("channelAdmin.transfer") { args, call in
            guard args.count == 2 else { return }
            var errors: [String: String] = [:]
            if case let .record(fields) = args[1] {
                for (key, value) in fields { errors[key] = value.text }
            }
            let event = args[0].text
            store.transfer(errors: errors) {
                call.send(event, [])
            }
        }
        libraries.implementAction("channelAdmin.twoStep") { _, _ in
            store.openTwoStep()
        }
        libraries.implementAction("channelAdmin.inactiveChannels") { _, _ in
            store.showInactiveChannels()
        }
        return libraries
    }

    static func code(_ error: UpdateChannelAdminRightsError) -> String {
        switch error {
        case .notMemberCannotInvite:
            return "notMemberCannotInvite"
        case .userBlocked:
            return "userBlocked"
        case .adminsTooMuch, .generic:
            return "generic"
        case .addMemberError(.bot):
            return "generic"
        case let .addMemberError(error):
            return code(error)
        }
    }

    static func code(_ error: AddChannelMemberError) -> String {
        switch error {
        case .notMutualContact:
            return "notMutualContact"
        case .limitExceeded:
            return "limitExceeded"
        case .botDoesntSupportGroups:
            return "botDoesntSupportGroups"
        case .tooMuchBots:
            return "tooMuchBots"
        case .tooMuchJoined:
            return "tooMuchJoined"
        case .restricted:
            return "restricted"
        case .kicked:
            return "kicked"
        case .bot:
            return "bot"
        case .generic:
            return "generic"
        }
    }

    static func code(_ error: ChatOwnershipTransferError) -> String {
        switch error {
        case .generic:
            return "generic"
        case .tooMuchJoined:
            return "tooMuchJoined"
        case .authSessionTooFresh:
            return "authSessionTooFresh"
        case .twoStepAuthMissing:
            return "twoStepAuthMissing"
        case .twoStepAuthTooFresh:
            return "twoStepAuthTooFresh"
        case .invalidPassword:
            return "invalidPassword"
        case .requestPassword:
            return "requestPassword"
        case .restricted:
            return "restricted"
        case .userBlocked:
            return "userBlocked"
        case .adminsTooMuch:
            return "adminsTooMuch"
        case .userPublicChannelsTooMuch:
            return "userPublicChannelsTooMuch"
        case .limitExceeded:
            return "limitExceeded"
        case .userLocatedGroupsTooMuch:
            return "userLocatedGroupsTooMuch"
        }
    }

    static func code(_ error: ConvertGroupToSupergroupError) -> String {
        switch error {
        case .tooManyChannels:
            return "convert.tooManyChannels"
        case .generic:
            return "convert.generic"
        }
    }
}

private final class ChannelAdminLoomStore {
    private let context: any AccountContextProtocol
    private var peerId: PeerId
    private let adminId: PeerId
    private let updated: (TelegramChatAdminRights?) -> Void
    private let upgradedToSupergroup: (PeerId, @escaping () -> Void) -> Void
    private let view = MetaDisposable()
    private let request = MetaDisposable()
    private let actions = DisposableSet()
    private var update: ((Value) -> Void)?

    init(context: any AccountContextProtocol, peerId: PeerId, adminId: PeerId, updated: @escaping (TelegramChatAdminRights?) -> Void, upgradedToSupergroup: @escaping (PeerId, @escaping () -> Void) -> Void) {
        self.context = context
        self.peerId = peerId
        self.adminId = adminId
        self.updated = updated
        self.upgradedToSupergroup = upgradedToSupergroup
    }

    deinit {
        view.dispose()
        request.dispose()
        actions.dispose()
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        self.update = update
        observe()
        return { [weak self] in
            self?.update = nil
            self?.view.set(nil)
            self?.request.set(nil)
        }
    }

    private func observe() {
        let peerId = self.peerId
        let adminId = self.adminId
        let guardBot = context.account.postbox.transaction { transaction -> Bool in
            (transaction.getPeerCachedData(peerId: peerId) as? CachedChannelData)?.guardBotId == adminId
        }
        let views = context.account.postbox.combinedView(keys: [.peer(peerId: peerId, components: .all), .peer(peerId: adminId, components: .all)])
        view.set((combineLatest(guardBot, views) |> deliverOnMainQueue).start(next: { [weak self] guardBot, combined in
            guard let self else { return }
            let channelView = combined.views[.peer(peerId: peerId, components: .all)] as? PeerView
            let adminView = combined.views[.peer(peerId: adminId, components: .all)] as? PeerView
            self.update?(self.info(chat: channelView.flatMap { $0.peers[$0.peerId] }, admin: adminView?.peers[adminId], guardBot: guardBot))
        }))
    }

    private func info(chat: Peer?, admin: Peer?, guardBot: Bool) -> Value {
        var kind = ""
        var creator = false
        var canAddAdmins = false
        var mine: Value = .null
        var mask: TelegramChatAdminRightsFlags = []
        var baseMask: TelegramChatAdminRightsFlags = []
        var inviteRestricted = false
        if let channel = chat as? TelegramChannel {
            switch channel.info {
            case .broadcast:
                kind = "broadcast"
                baseMask = .internal_broadcastSpecific
            case .group:
                kind = channel.flags.contains(.isForum) ? "forum" : "supergroup"
                baseMask = .internal_groupSpecific
            }
            creator = channel.flags.contains(.isCreator)
            canAddAdmins = channel.hasPermission(.addAdmins)
            mine = ChannelAdminLoomLibrary.names(channel.adminRights?.rights)
            mask = .peerSpecific(peer: .channel(channel))
            inviteRestricted = channel.defaultBannedRights?.flags.contains(.banAddMembers) ?? false
        } else if let group = chat as? TelegramGroup {
            kind = "group"
            if case .creator = group.role {
                creator = true
            }
            mask = .internal_groupSpecific
            baseMask = .internal_groupSpecific
            inviteRestricted = group.defaultBannedRights?.flags.contains(.banAddMembers) ?? false
        }
        var member: [String: Value] = ["id": .string(""), "title": .string(""), "bot": .bool(false), "guardBot": .bool(false), "deleted": .bool(false), "me": .bool(false)]
        if let admin {
            member = [
                "id": .string(String(admin.id.toInt64())),
                "title": .string(admin.displayTitle),
                "bot": .bool(admin.isBot),
                "guardBot": .bool((admin as? TelegramUser)?.botInfo?.flags.contains(.isGuardBot) == true),
                "deleted": .bool(admin.isDeleted),
                "me": .bool(admin.id == context.account.peerId),
            ]
        }
        return .record([
            "ready": .bool(true),
            "kind": .string(kind),
            "creator": .bool(creator),
            "canAddAdmins": .bool(canAddAdmins),
            "mine": mine,
            "mask": ChannelAdminLoomLibrary.names(mask),
            "baseMask": ChannelAdminLoomLibrary.names(baseMask),
            "groupMask": ChannelAdminLoomLibrary.names(.internal_groupSpecific),
            "inviteRestricted": .bool(inviteRestricted),
            "title": .string(chat?.displayTitle ?? ""),
            "guardBot": .bool(guardBot),
            "admin": .record(member),
        ])
    }

    func update(_ flags: TelegramChatAdminRightsFlags?, rank: String?, guardBot: Bool, reply: @escaping (String) -> Void) {
        let rights = flags.map { TelegramChatAdminRights(rights: $0) }
        request.set((context.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: peerId, memberId: adminId, adminRights: rights, rank: rank, guardBotId: guardBot ? adminId : nil) |> deliverOnMainQueue).start(error: { error in
            reply(ChannelAdminLoomLibrary.code(error))
        }, completed: { [weak self] in
            self?.updated(rights)
            reply("")
        }))
    }

    func addMember(reply: @escaping (String) -> Void) {
        let context = self.context
        let peerId = self.peerId
        let adminId = self.adminId
        request.set((context.peerChannelMemberCategoriesContextsManager.addMembers(peerId: peerId, memberIds: [adminId]) |> deliverOnMainQueue).start(next: { _ in
            reply("")
        }, error: { error in
            switch error {
            case .notMutualContact, .limitExceeded, .tooMuchJoined, .generic, .kicked:
                LoomScreens.open("invite.privacyLimited", context: context, state: ["peerId": .int(Int(peerId.toInt64())), "ids": .list([.int(Int(adminId.toInt64()))])], presentation: .modal)
            case let .restricted(peer):
                LoomScreens.open("invite.privacyLimited", context: context, state: ["peerId": .int(Int(peerId.toInt64())), "ids": .list([.int(Int(adminId.toInt64()))])], native: ["forbidden": peer.map { [$0] } ?? []], presentation: .modal)
            default:
                break
            }
            reply("failed")
        }))
    }

    func joinRequests(_ on: Bool, reply: @escaping (String) -> Void) {
        let signal = context.engine.peers.toggleChannelJoinRequest(peerId: peerId, enabled: true, guardBotId: on ? adminId : nil) |> deliverOnMainQueue
        _ = signal.start(error: { _ in
            reply("failed")
        }, completed: {
            reply("")
        })
    }

    func addGroupAdmin(reply: @escaping (String) -> Void) {
        request.set((context.engine.peers.addGroupAdmin(peerId: peerId, adminId: adminId) |> deliverOnMainQueue).start(error: { _ in
            reply("failed")
        }, completed: {
            reply("")
        }))
    }

    func removeGroupAdmin(reply: @escaping (String) -> Void) {
        request.set((context.engine.peers.removeGroupAdmin(peerId: peerId, adminId: adminId) |> deliverOnMainQueue).start(error: { _ in
            reply("failed")
        }, completed: { [weak self] in
            self?.updated(nil)
            reply("")
        }))
    }

    func upgrade(_ flags: TelegramChatAdminRightsFlags, rank: String?, guardBot: Bool, reply: @escaping (String) -> Void) {
        let context = self.context
        let adminId = self.adminId
        let rights = TelegramChatAdminRights(rights: flags)
        let signal = context.engine.peers.convertGroupToSupergroup(peerId: peerId)
            |> mapError { ChannelAdminLoomLibrary.code($0) }
            |> mapToSignal { upgradedPeerId -> Signal<PeerId, String> in
                context.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: upgradedPeerId, memberId: adminId, adminRights: rights, rank: rank, guardBotId: guardBot ? adminId : nil)
                    |> mapError { ChannelAdminLoomLibrary.code($0) }
                    |> map { _ in upgradedPeerId }
            }
            |> deliverOnMainQueue
        request.set(showModalProgress(signal: signal, for: context.window).start(next: { [weak self] upgradedPeerId in
            guard let self else { return }
            var finished = false
            let (disposable, _) = context.peerChannelMemberCategoriesContextsManager.admins(peerId: upgradedPeerId, updated: { [weak self] state in
                if case .ready = state.loadingState, !finished {
                    finished = true
                    self?.upgradedToSupergroup(upgradedPeerId, {})
                    reply("")
                }
            })
            self.actions.add(disposable)
        }, error: { code in
            reply(code)
        }))
    }

    func checkTransfer(reply: @escaping (String) -> Void) {
        actions.add(showModalProgress(signal: context.engine.peers.checkOwnershipTranfserAvailability(memberId: adminId), for: context.window).start(error: { error in
            reply(ChannelAdminLoomLibrary.code(error))
        }))
    }

    func upgradeForTransfer(reply: @escaping (String) -> Void) {
        actions.add(showModalProgress(signal: context.engine.peers.convertGroupToSupergroup(peerId: peerId), for: context.window).start(next: { [weak self] upgradedPeerId in
            self?.upgradedToSupergroup(upgradedPeerId, { [weak self] in
                guard let self else { return }
                self.peerId = upgradedPeerId
                if self.update != nil {
                    self.observe()
                }
                reply("")
            })
        }, error: { error in
            reply(ChannelAdminLoomLibrary.code(error))
        }))
    }

    func transfer(errors: [String: String], completion: @escaping () -> Void) {
        let context = self.context
        let peerId = self.peerId
        let adminId = self.adminId
        let password = InputPasswordController(context: context, title: L.channel.adminTransferOwnershipPasswordTitle, desc: L.channel.adminTransferOwnershipPasswordDesc, checker: { pwd in
            return context.peerChannelMemberCategoriesContextsManager.transferOwnership(peerId: peerId, memberId: adminId, password: pwd)
                |> deliverOnMainQueue
                |> ignoreValues
                |> `catch` { error -> Signal<Never, InputPasswordValueError> in
                    switch error {
                    case .invalidPassword:
                        return .fail(.wrong)
                    default:
                        if let text = errors[ChannelAdminLoomLibrary.code(error)], !text.isEmpty {
                            return .fail(.custom(text))
                        } else {
                            return .fail(.generic)
                        }
                    }
                }
                |> afterCompleted {
                    completion()
                    _ = showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 2.0).start()
                }
        })
        if let password {
            showModal(with: password, for: context.window)
        }
    }

    func openTwoStep() {
        let context = self.context
        if let emptyChatType = FeatureNavigationHooks.shared.emptyChatControllerType() {
            context.bindings.rootNavigation().removeUntil(emptyChatType)
        }
        let presentController: (ViewController, Bool, Bool) -> Void = { controller, isRoot, animated in
            let navigation = context.bindings.rootNavigation()
            if isRoot, let emptyChatType = FeatureNavigationHooks.shared.emptyChatControllerType() {
                navigation.removeUntil(emptyChatType)
            }
            if !animated {
                navigation.stackInsert(controller, at: navigation.stackCount)
            } else {
                navigation.push(controller)
            }
        }
        LoomScreens.open("settings.twostep", context: context, native: ["presentController": presentController], presentation: .push)
    }

    func showInactiveChannels() {
        AppActions.perform(.featureShowInactiveChannels, context, (.upgrade, nil))
    }
}
