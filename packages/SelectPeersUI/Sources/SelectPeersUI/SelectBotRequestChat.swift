import Foundation
import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import Localization
import TelegramTheme
import TelegramIconsTheme
import TelegramContext
import TelegramUtils
import BasicAlerts

 class SelectChatComplicated : SelectChatsBehavior {
    private let peerType: ReplyMarkupButtonRequestPeerType
    private let context: any AccountContextProtocol
    
    var createGroup:(()->Void)?
    var createChannel:(()->Void)?

    
     init(peerType: ReplyMarkupButtonRequestPeerType, context: any AccountContextProtocol, limit: Int32) {
        self.peerType = peerType
        self.context = context
        super.init(settings: [.remote, .contacts], limit: limit)
    }
     
     override func limitReached() {
         alert(for: context.window, info: L.selectPeers.limitReached("\(limit)"))
     }
    
    override func filterPeer(_ peer: Peer) -> Bool {
        switch peerType {
        case .createBot:
            return false
        case let .user(user):
            if (!peer.isUser && !peer.isBot) || peer.isDeleted {
                return false
            }
            if let isBot = user.isBot {
                if isBot {
                    if !peer.isBot {
                        return false
                    }
                } else {
                    if peer.isBot {
                        return false
                    }
                }
            } else if peer.isBot {
                return false
            }
            if let isPremium = user.isPremium {
                if isPremium {
                    if !peer.isPremium {
                        return false
                    }
                } else {
                    if peer.isPremium {
                        return false
                    }
                }
            }
            return true
        case let .group(group):
            let isGroup = peer.isGroup || peer.isSupergroup || peer.isGigagroup
            
            if !isGroup {
                return false
            }
            
            if group.isCreator {
                if !peer.groupAccess.isCreator {
                    return false
                }
            }
            if let hasUsername = group.hasUsername {
                let username = peer.usernames.first(where: { $0.isActive })?.username ?? peer.username
                if hasUsername {
                    if username == nil {
                        return false
                    }
                } else {
                    if username != nil {
                        return false
                    }
                }
            }
            if let isForum = group.isForum {
                if isForum {
                    if !peer.isForum {
                        return false
                    }
                } else {
                    if peer.isForum {
                        return false
                    }
                }
            }
            if group.botParticipant {
                if !peer.groupAccess.canAddMembers {
                    return false
                }
            }
            if let userAdminRights = group.userAdminRights {
                if let peer = peer as? TelegramChannel {
                    let intersection = userAdminRights.rights.intersection(peer.adminRights?.rights ?? [])
                    if intersection != userAdminRights.rights {
                        return false
                    }
                } else if peer.isAdmin {
                    return true
                } else {
                    return false
                }
            }
            return true
        case let .channel(channel):
            
            if !peer.isChannel {
                return false
            }
            
            if channel.isCreator {
                if !peer.groupAccess.isCreator {
                    return false
                }
            }
            if let hasUsername = channel.hasUsername {
                let username = peer.usernames.first(where: { $0.isActive })?.username ?? peer.username
                if hasUsername {
                    if username == nil {
                        return false
                    }
                } else {
                    if username != nil {
                        return false
                    }
                }
            }
            if let userAdminRights = channel.userAdminRights {
                if let peer = peer as? TelegramChannel {
                    let intersection = userAdminRights.rights.intersection(peer.adminRights?.rights ?? [])
                    if intersection != userAdminRights.rights {
                        return false
                    }
                } else {
                    return false
                }
            }
            return true
        }
    }
    
    override func makeEntries(_ peers: [Peer], _ presence: [PeerId : PeerPresence], isSearch: Bool) -> [SelectPeerEntry] {
        var entries: [SelectPeerEntry] = []
        let peerType = self.peerType
        let requirements = NSMutableAttributedString()
        
        switch peerType {
        case .createBot:
            break
        case .user(let user):
            if let isPremium = user.isPremium {
                if isSearch {
                    requirements.append(string: L.choosePeer.requirementsTitle, color: theme.colors.listGrayText, font: .medium(.text))
                    requirements.append(string: "\n", font: .medium(.text))
                }
                if isPremium {
                    requirements.append(string: L.choosePeer.requirementsUserPremium, color: theme.colors.grayText, font: .normal(.text))
                } else {
                    requirements.append(string: L.choosePeer.requirementsUserNonPremium, color: theme.colors.grayText, font: .normal(.text))
                }
            }
        case .group(let group):
            if group.userAdminRights != nil || group.isForum != nil || group.isCreator || group.hasUsername != nil {
                if isSearch {
                    requirements.append(string: L.choosePeer.requirementsTitle, color: theme.colors.listGrayText, font: .medium(.text))
                }

                if let hasUsername = group.hasUsername {
                    requirements.append(string: "\n", font: .medium(.text))
                    if hasUsername {
                        requirements.append(string: L.choosePeer.requirementsGroupPublic, color: theme.colors.grayText, font: .normal(.text))
                    } else {
                        requirements.append(string: L.choosePeer.requirementsGroupPrivate, color: theme.colors.grayText, font: .normal(.text))
                    }
                }
                if group.isCreator {
                    requirements.append(string: "\n", font: .medium(.text))
                    requirements.append(string: L.choosePeer.requirementsGroupOwner, color: theme.colors.grayText, font: .normal(.text))
                }
                if let isForum = group.isForum {
                    requirements.append(string: "\n", font: .medium(.text))
                    if isForum {
                        requirements.append(string: L.choosePeer.requirementsGroupForum, color: theme.colors.grayText, font: .normal(.text))
                    } else {
                        requirements.append(string: L.choosePeer.requirementsGroupNonForum, color: theme.colors.grayText, font: .normal(.text))
                    }
                }
                if let userAdminRights = group.userAdminRights {
                    
                    let all: [TelegramChatAdminRightsFlags] = [.canChangeInfo, .canPostMessages, .canManageDirect, .canEditMessages, .canDeleteMessages, .canPostStories, .canEditStories, .canDeleteStories, .canBanUsers, .canInviteUsers, .canPinMessages, .canAddAdmins, .canBeAnonymous, .canManageCalls, .canManageTopics]
                    
                    var texts: [String] = []
                    for right in all {
                        if userAdminRights.rights.contains(right) {
                            texts.append(SelectPeersHooks.shared.stringForRight(right, true, nil))
                        }
                    }
                    if !texts.isEmpty {
                        requirements.append(string: "\n", font: .medium(.text))
                        requirements.append(string: L.choosePeer.requirementsGroupAdminRights(texts.joined(separator: ", ")), color: theme.colors.grayText, font: .normal(.text))
                    }
                }
            }
        case .channel(let channel):
            if channel.userAdminRights != nil || channel.isCreator || channel.hasUsername != nil {
                if isSearch {
                    requirements.append(string: L.choosePeer.requirementsTitle, color: theme.colors.listGrayText, font: .medium(.text))
                }
                if let hasUsername = channel.hasUsername {
                    requirements.append(string: "\n", font: .medium(.text))
                    if hasUsername {
                        requirements.append(string: L.choosePeer.requirementsChannelPublic, color: theme.colors.grayText, font: .normal(.text))
                    } else {
                        requirements.append(string: L.choosePeer.requirementsChannelPrivate, color: theme.colors.grayText, font: .normal(.text))
                    }
                }
                if channel.isCreator {
                    requirements.append(string: "\n", font: .medium(.text))
                    requirements.append(string: L.choosePeer.requirementsChannelOwner, color: theme.colors.grayText, font: .normal(.text))
                }
                if let botRights = channel.botAdminRights {
                    
                    let all: [TelegramChatAdminRightsFlags] = [.canChangeInfo, .canPostMessages, .canManageDirect, .canEditMessages, .canDeleteMessages, .canBanUsers, .canInviteUsers, .canPinMessages, .canAddAdmins, .canBeAnonymous, .canManageCalls, .canManageTopics]
                    
                    var texts: [String] = []
                    for right in all {
                        if botRights.rights.contains(right) {
                            texts.append(SelectPeersHooks.shared.stringForRight(right, true, nil))
                        }
                    }
                    if !texts.isEmpty {
                        requirements.append(string: "\n", font: .medium(.text))
                        requirements.append(string: L.choosePeer.requirementsChannelAdminRights(texts.joined(separator: ", ")), color: theme.colors.grayText, font: .normal(.text))
                    }
                }
            }
        }
        
        
        var index:Int32 = 0
        for value in peers {
            if filterPeer(value) {
                entries.append(.peer(SelectPeerValue(peer: value, presence: presence[value.id], subscribers: nil, ignoreStatus: true), index, true))
                index += 1
            }
        }
        
        if entries.isEmpty, !isSearch {
            let button: String
            let create: (() -> Void)?
            switch peerType {
            case .channel:
                button = L.choosePeer.requirementsGroupCreate
                create = createChannel
            case .group:
                button = L.choosePeer.requirementsChannelCreate
                create = createGroup
            case .user, .createBot:
                button = ""
                create = nil
            }
            entries.append(.botRequestEmpty(requirements: requirements.trimmed, button: button, create: create))
        }
        
        
        if !requirements.string.isEmpty, isSearch {
            if entries.isEmpty {
                entries.append(.searchEmpty(.init(), theme.icons.emptySearch))
            }
            entries.insert(.requirements(requirements), at: 0)
            struct CreateTuple {
                let icon: CGImage
                let name: String
                let action: (()->Void)?
            }
            let tuple: CreateTuple?

            switch peerType {
            case .group:
                tuple = .init(icon: theme.icons.select_peer_create_group, name: L.choosePeer.requirementsGroupCreate, action: self.createGroup)
            case .channel:
                tuple = .init(icon: theme.icons.select_peer_create_channel, name: L.choosePeer.requirementsChannelCreate, action: self.createChannel)
            case .user, .createBot:
                tuple = nil
            }
            if let tuple = tuple {
                entries.append(.actionButton(tuple.name, tuple.icon, 0, SelectPeersTheme(), { _ in
                    tuple.action?()
                }, true, theme.colors.accent))
            }
        }
               
      
        return entries.sorted(by: <)
    }
}

public func selectSpecificPeer(context: any AccountContextProtocol, peerType: ReplyMarkupButtonRequestPeerType, messageId: MessageId, buttonId: Int32, maxQuantity: Int32) {

    if case let .createBot(createBot) = peerType {
        let botPeerId = messageId.peerId
        _ = (context.account.postbox.loadedPeerWithId(botPeerId) |> deliverOnMainQueue).start(next: { peer in
            let managerUsername = peer.username ?? peer.displayTitle
            let controller = AppActions.perform(.selectPeersMakeCreateBotModalController, context, (managerUsername, createBot.suggestedUsername ?? "", createBot.suggestedName, { createdBotId in
                guard let createdBotId else {
                    return
                }
                let signal = context.engine.peers.sendBotRequestedPeer(messageId: messageId, buttonId: buttonId, requestedPeerIds: [createdBotId])
                _ = showModalProgress(signal: signal, for: context.window).start(error: { _ in
                    showModalText(for: context.window, text: L.unscoped.unknownError)
                })
            })) ?? nil
            if let controller { showModal(with: controller, for: context.window) }
        })
        return
    }

    let title: String
    switch peerType {
    case let .user(user):
        if let isBot = user.isBot {
            if isBot {
                if maxQuantity > 1 {
                    title = L.choosePeer.titleBotMultiple
                } else {
                    title = L.choosePeer.titleBot
                }
            } else {
                if maxQuantity > 1 {
                    title = L.choosePeer.titleUserMultiple
                } else {
                    title = L.choosePeer.titleUser
                }
            }
        } else {
            if maxQuantity > 1 {
                title = L.choosePeer.titleUserMultiple
            } else {
                title = L.choosePeer.titleUser
            }
        }
    case .group:
        title = L.choosePeer.titleGroup
    case .channel:
        title = L.choosePeer.titleChannel
    case .createBot:
        return
    }
    
    let invoke:([PeerId])->Void = { peerIds in
        
        let signal = context.engine.peers.sendBotRequestedPeer(messageId: messageId, buttonId: buttonId, requestedPeerIds: peerIds)
        _ = showModalProgress(signal: signal, for: context.window).start(error: { error in
            showModalText(for: context.window, text: L.unscoped.unknownError)
        })
        
        
    }
    
    let behaviour = SelectChatComplicated(peerType: peerType, context: context, limit: maxQuantity)
    
    behaviour.createGroup = {
        var requires: CreateGroupRequires = []
        switch peerType {
        case let .group(group):
            if let username = group.hasUsername {
                if username {
                    requires.insert(.username)
                }
            }
            if let isForum = group.isForum {
                if isForum {
                    requires.insert(.forum)
                }
            }
        default:
            break
        }
        closeAllModals(window: context.window)
        AppActions.perform(.selectPeersCreateGroupDirectly, context, ([messageId.peerId], requires, { peerId in
            invoke([peerId])
        }))
    }
    behaviour.createChannel = {
        var requires: CreateChannelRequires = []
        switch peerType {
        case let .channel(channel):
            if let username = channel.hasUsername {
                if username {
                    requires.insert(.username)
                }
            }
        default:
            break
        }
        guard let controller = AppActions.perform(.selectPeersMakeCreateChannelController, context, (requires, { peerId in
            AppActions.perform(.selectPeersNavigateToChat, context, (context.bindings.rootNavigation(), .peer(peerId)))
            invoke([peerId])
        })) ?? nil else { return }
        context.bindings.rootNavigation().push(controller)
        closeAllModals(window: context.window)
    }
    _ = selectModalPeers(window: context.window, context: context, title: title, limit: maxQuantity, behavior: behaviour).start(next: { peerIds in
        invoke(peerIds)

    })
}

public func selectSpecificPeerForWebView(context: any AccountContextProtocol, peerType: ReplyMarkupButtonRequestPeerType, botPeerId: PeerId, requestId: String, buttonId: Int32, maxQuantity: Int32, window: Window, completion: @escaping (Bool) -> Void) {

    if case let .createBot(createBot) = peerType {
        _ = (context.account.postbox.loadedPeerWithId(botPeerId) |> deliverOnMainQueue).start(next: { peer in
            let managerUsername = peer.username ?? peer.displayTitle
            let controller = AppActions.perform(.selectPeersMakeCreateBotModalController, context, (managerUsername, createBot.suggestedUsername ?? "", createBot.suggestedName, { createdBotId in
                guard let createdBotId else {
                    completion(false)
                    return
                }
                let signal = context.engine.peers.sendBotRequestedPeer(peerId: botPeerId, requestId: requestId, buttonId: buttonId, requestedPeerIds: [createdBotId])
                _ = showModalProgress(signal: signal, for: window).start(next: {
                    completion(true)
                }, error: { _ in
                    showModalText(for: window, text: L.unscoped.unknownError)
                    completion(false)
                })
            })) ?? nil
            if let controller {
                showModal(with: controller, for: window)
            } else {
                completion(false)
            }
        })
        return
    }

    let title: String
    switch peerType {
    case let .user(user):
        if let isBot = user.isBot {
            if isBot {
                if maxQuantity > 1 {
                    title = L.choosePeer.titleBotMultiple
                } else {
                    title = L.choosePeer.titleBot
                }
            } else {
                if maxQuantity > 1 {
                    title = L.choosePeer.titleUserMultiple
                } else {
                    title = L.choosePeer.titleUser
                }
            }
        } else {
            if maxQuantity > 1 {
                title = L.choosePeer.titleUserMultiple
            } else {
                title = L.choosePeer.titleUser
            }
        }
    case .group:
        title = L.choosePeer.titleGroup
    case .channel:
        title = L.choosePeer.titleChannel
    case .createBot:
        return
    }

    let invoke:([PeerId])->Void = { peerIds in
        let signal = context.engine.peers.sendBotRequestedPeer(peerId: botPeerId, requestId: requestId, buttonId: buttonId, requestedPeerIds: peerIds)
        _ = showModalProgress(signal: signal, for: window).start(next: {
            completion(true)
        }, error: { error in
            showModalText(for: window, text: L.unscoped.unknownError)
            completion(false)
        })
    }

    let behaviour = SelectChatComplicated(peerType: peerType, context: context, limit: maxQuantity)

    behaviour.createGroup = {
        var requires: CreateGroupRequires = []
        switch peerType {
        case let .group(group):
            if let username = group.hasUsername {
                if username {
                    requires.insert(.username)
                }
            }
            if let isForum = group.isForum {
                if isForum {
                    requires.insert(.forum)
                }
            }
        default:
            break
        }
        closeAllModals(window: window)
        AppActions.perform(.selectPeersCreateGroupDirectly, context, ([botPeerId], requires, { peerId in
            invoke([peerId])
        }))
    }
    behaviour.createChannel = {
        var requires: CreateChannelRequires = []
        switch peerType {
        case let .channel(channel):
            if let username = channel.hasUsername {
                if username {
                    requires.insert(.username)
                }
            }
        default:
            break
        }
        guard let controller = AppActions.perform(.selectPeersMakeCreateChannelController, context, (requires, { peerId in
            AppActions.perform(.selectPeersNavigateToChat, context, (context.bindings.rootNavigation(), .peer(peerId)))
            invoke([peerId])
        })) ?? nil else { return }
        context.bindings.rootNavigation().push(controller)
        closeAllModals(window: window)
    }
    _ = selectModalPeers(window: window, context: context, title: title, limit: maxQuantity, behavior: behaviour).start(next: { peerIds in
        invoke(peerIds)
    }, completed: {
    })
}
