import ImageDecodeXPC
import Cocoa
import Accelerate
import ComponentsUI
import TGUIKit
import UniqueGiftBackground
import AvatarEditorUI
import Postbox
import SwiftSignalKit
import TelegramCore
import ColorPalette
import TelegramMedia
import TelegramMediaUtils
import AlertsUI
import AudioPlayerCore
import AvatarUI
import ChatListUI
import EntertainmentUI
import GalleryUI
import GeneralRows
import InAppSettings
import LocalAnimations
import Localization
import PremiumStatusUI
import PremiumUI
import StarsUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import AppAnalytics

private func profileButtonColor(over background: NSColor, isDark: Bool) -> NSColor {
    let base = background.usingColorSpace(.sRGB) ?? background
    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
    base.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    let blend: CGFloat = isDark ? 0 : 1
    let opacity: CGFloat = 0.25
    func overlay(_ channel: CGFloat) -> CGFloat {
        let value = channel < 0.5 ? 2 * channel * blend : 1 - 2 * (1 - channel) * (1 - blend)
        return channel + (max(0, min(1, value)) - channel) * opacity
    }
    return NSColor(srgbRed: overlay(red), green: overlay(green), blue: overlay(blue), alpha: 1)
}

private func actionItems<Context: AccountContextProtocol>(item: PeerInfoHeadItem<Context>, width: CGFloat, theme: TelegramPresentationTheme) -> [ActionItem] {
    
    var items:[ActionItem] = []
    var analyticsItems: [ObjectIdentifier: AnalyticsMenuItems.PeerInfoMore] = [:]
    func markAnalytics(_ value: AnalyticsMenuItems.PeerInfoMore) {
        if let last = items.last {
            analyticsItems[ObjectIdentifier(last)] = value
        }
    }
    
    func notificationIcon(isMuted: Bool) -> CGImage {
        let showsMuted = item.usesProfileLayout ? isMuted : !isMuted
        return showsMuted ? theme.icons.profile_mute : theme.icons.profile_unmute
    }

    let rowItemsCount: Int
    if item.usesProfileLayout {
        rowItemsCount = min(5, max(1, Int((item.profileBandWidth - 32) / ActionButton.profileCircleSize)))
    } else {
        let inset = ActionItem.actionItemInsetWidth(isColorfull: item.nameColor != nil)
        let pitch = ActionItem.actionItemWidth + inset
        rowItemsCount = min(4, max(1, Int(ceil((width + inset) / pitch)) - 1))
    }



    if let peer = item.peer as? TelegramUser, let arguments = item.arguments as? UserInfoArguments<Context>, peer.id != item.context.peerId {
        if !(item.peerView.peers[item.peerView.peerId] is TelegramSecretChat), !item.arguments.openedFromChat {
            items.append(ActionItem(text: strings().peerInfoActionMessage, color: item.accentColor, image: theme.icons.profile_message, animation: .menu_show_message, action: arguments.sendMessage))
        }
        if peer.canCall, !isServicePeer(peer) && !peer.rawDisplayTitle.isEmpty {
            if let cachedData = item.peerView.cachedData as? CachedUserData, cachedData.voiceCallsAvailable {
                items.append(ActionItem(text: strings().peerInfoActionCall, color: item.accentColor, image: theme.icons.profile_call, animation: .menu_call, action: {
                    arguments.call(false)
                }))
            }
        }
        
        let videoConfiguration: VideoCallsConfiguration = VideoCallsConfiguration(appConfiguration: item.context.appConfiguration)
        
        let isVideoPossible: Bool
        switch videoConfiguration.videoCallsSupport {
        case .disabled:
            isVideoPossible = false
        case .full:
            isVideoPossible = true
        case .onlyVideo:
            isVideoPossible = true
        }
        
        
        
        
        if peer.canCall && peer.id != item.context.peerId, !isServicePeer(peer) && !peer.rawDisplayTitle.isEmpty, isVideoPossible {
            if let cachedData = item.peerView.cachedData as? CachedUserData, cachedData.videoCallsAvailable {
                items.append(ActionItem(text: strings().peerInfoActionVideoCall, color: item.accentColor, image: theme.icons.profile_video_call, animation: .menu_video_call, action: {
                    arguments.call(true)
                }))
            }
        }
        if peer.id != item.context.peerId {
            let value = item.peerView.notificationSettings?.isRemovedFromTotalUnreadCount(default: item.mutedByDefault) ?? false
            items.append(ActionItem(text: value ? strings().peerInfoActionUnmute : strings().peerInfoActionMute, color: item.accentColor, image: notificationIcon(isMuted: value), animation: .menu_mute, action: {
                arguments.toggleNotifications(value)
            }))
        }
        
        if !peer.isBot {
            if peerInfoUserReportTarget(peer, accountPeerId: item.context.peerId) != nil {
                items.append(ActionItem(text: strings().peerInfoActionReport, color: item.accentColor, image: theme.icons.profile_report, animation: .menu_report, action: {
                    arguments.reportUser(peer)
                }))
                markAnalytics(.report)
            }

            let payStars = (item.peerView.cachedData as? CachedUserData)?.sendPaidMessageStars != nil
            if !(item.peerView.peers[item.peerView.peerId] is TelegramSecretChat), arguments.context.peerId != peer.id, !isServicePeer(peer) && !peer.rawDisplayTitle.isEmpty, !payStars {
                items.append(ActionItem(text: strings().peerInfoActionSecretChat, color: item.accentColor, image: theme.icons.profile_secret_chat, animation: .menu_lock, action: arguments.startSecretChat))
            }
            if peer.id != item.context.peerId, item.peerView.peerIsContact, peer.phone != nil {
                items.append(ActionItem(text: strings().peerInfoActionShare, color: item.accentColor, image: theme.icons.profile_share, animation: .menu_forward, action: arguments.shareContact))
                markAnalytics(.share)
            }
            if peer.id != item.context.peerId, !peer.isDeleted, let cachedData = item.peerView.cachedData as? CachedUserData {
                if cachedData.disallowedGifts != .All {
                    items.append(ActionItem(text: strings().peerInfoActionSendGift, color: item.accentColor, image: theme.icons.profile_share, animation: .menu_gift, action: {
                        arguments.giftPremium(cachedData.birthday?.isEligble == true)
                    }))
                }
            }
            if #available(macOS 10.15, *), item.context.appConfiguration.getBoolValue("wallet_available", orElse: false), item.peerView.peerId.namespace == Namespaces.Peer.CloudUser,
               peer.id != item.context.peerId, !peer.isDeleted, peer.botInfo == nil, !peer.flags.contains(.isSupport) {
                let context = item.context
                items.append(ActionItem(text: strings().peerInfoHeadItemSendMoney, color: item.accentColor, image: theme.icons.profile_share, animation: .menu_gram, action: {
                    guard PeerInfoUIHooks.shared.walletHooks.hasWallet(context) else {
                        return
                    }
                    PeerInfoUIHooks.shared.walletHooks.sendMoneyObserved(context, peer, analyticsContext: arguments.captureAnalyticsContext())
                }))
            }
            if !(item.peerView.peers[item.peerView.peerId] is TelegramSecretChat), let cachedData = item.peerView.cachedData as? CachedUserData {
                let copyProtectionEnabled = cachedData.flags.contains(.myCopyProtectionEnabled)
                items.append(ActionItem(text: copyProtectionEnabled ? strings().peerInfoCopyProtectionEnableSharing : strings().peerInfoCopyProtectionDisableSharing, color: item.accentColor, image: theme.icons.profile_share, animation: copyProtectionEnabled ? .menu_enable_sharing :  .menu_disable_sharing, action: {
                    if copyProtectionEnabled {
                        if !arguments.context.isPremium {
                            showModalText(for: arguments.context.window, text: strings().peerInfoCopyProtectionRequiresPremium, button: strings().alertLearnMore, callback: { _ in
                                prem(with: PremiumBoardingController(context: arguments.context, source: .noforwards, openFeatures: true), for: arguments.context.window)
                            })
                            return
                        }
                        let otherHasCopyProtection = cachedData.flags.contains(.copyProtectionEnabled)
                        if otherHasCopyProtection != copyProtectionEnabled {
                            verifyAlert_button(for: arguments.context.window, header: strings().peerInfoCopyProtectionEnableSharingConfirmHeader, information: strings().peerInfoCopyProtectionEnableSharingConfirmText(peer.displayTitle), ok: strings().peerInfoCopyProtectionEnableSharingConfirmOK, successHandler: { _ in
                                arguments.toggleCopyProtection(false)
                            })
                        } else {
                            arguments.toggleCopyProtection(false)
                        }
                    } else {
                        if FastSettings.disableSharingModalShownCountAndIncrement() >= 3 && arguments.context.isPremium {
                            if !arguments.context.isPremium {
                                showModalText(for: arguments.context.window, text: strings().peerInfoCopyProtectionRequiresPremium, button: strings().alertLearnMore, callback: { _ in
                                    prem(with: PremiumBoardingController(context: arguments.context, source: .noforwards, openFeatures: true), for: arguments.context.window)
                                })
                                return
                            }
                            arguments.toggleCopyProtection(true)
                        } else {
                            PeerInfoUIHooks.shared.showDisableSharingModal(arguments.context, peer.id, arguments.toggleCopyProtection)
                        }
                    }
                }))
            }
            if peer.id != item.context.peerId, let cachedData = item.peerView.cachedData as? CachedUserData, item.peerView.peerIsContact {
                items.append(ActionItem(text: (!cachedData.isBlocked ? strings().peerInfoBlockUser : strings().peerInfoUnblockUser), color: item.accentColor, image: !cachedData.isBlocked ? theme.icons.profile_block : theme.icons.profile_unblock, animation: cachedData.isBlocked ? .menu_unblock : .menu_restrict, destruct: true, action: {
                    arguments.updateBlocked(peer: peer, !cachedData.isBlocked, false)
                }))
                markAnalytics(cachedData.isBlocked ? .unblock : .block)
            }
        } else if let botInfo = peer.botInfo {
            
            if peer.id != verifyCodePeerId, let cachedData = item.peerView.cachedData as? CachedUserData {
                items.append(ActionItem(text: !cachedData.isBlocked ? strings().peerInfoStopBot : strings().peerInfoRestartBot, color: item.accentColor, image: !cachedData.isBlocked ? theme.icons.profile_block : theme.icons.profile_unblock, animation: cachedData.isBlocked ? .menu_unblock : .menu_restrict, destruct: true, action: {
                    arguments.updateBlocked(peer: peer, !cachedData.isBlocked, true)
                }))
                markAnalytics(cachedData.isBlocked ? .unblock : .block)
            }

            if let address = peer.addressName, !address.isEmpty {
                items.append(ActionItem(text: strings().peerInfoBotShare, color: item.accentColor, image: theme.icons.profile_share, animation: .menu_forward, action: {
                    arguments.botShare(address)
                }))
                markAnalytics(.share)
            }
            
            if botInfo.flags.contains(.worksWithGroups) {
                items.append(ActionItem(text: strings().peerInfoBotAddToGroup, color: item.accentColor, image: theme.icons.profile_more, animation: .menu_plus, action: arguments.botAddToGroup))
            }
           
            if let cachedData = item.peerView.cachedData as? CachedUserData, let cachedInfo = cachedData.botInfo {
                for command in cachedInfo.commands {
                    if command.text == "settings" {
                        items.append(ActionItem(text: strings().peerInfoBotSettings, color: item.accentColor, image: theme.icons.profile_more, animation: .menu_plus, action: arguments.botSettings))
                    }
                    if command.text == "help" {
                        items.append(ActionItem(text: strings().peerInfoBotHelp, color: item.accentColor, image: theme.icons.profile_more, animation: .menu_plus, action: arguments.botHelp))
                    }
                    if command.text == "privacy" {
                        items.append(ActionItem(text: strings().peerInfoBotPrivacy, color: item.accentColor, image: theme.icons.profile_more, animation: .menu_plus, action: arguments.botPrivacy))
                    }
                }
                if peer.id != verifyCodePeerId, !botInfo.flags.contains(.canEdit) {
                    items.append(ActionItem(text: strings().peerInfoReportBot, color: item.accentColor, image: theme.icons.profile_report, animation: .menu_report, action: arguments.reportBot))
                    markAnalytics(.report)
                }
                
                
            }
        }
        
    } else if let peer = item.peer, peer.isSupergroup || peer.isGroup, let arguments = item.arguments as? GroupInfoArguments<Context> {
        let access = peer.groupAccess
        
       
        if access.canAddMembers {
            items.append(ActionItem(text: strings().peerInfoActionAddMembers, color: item.accentColor, image: theme.icons.profile_add_member, animation: .menu_plus, action: {
                arguments.addMember(access.canCreateInviteLink)
            }))
        }
        if let value = item.peerView.notificationSettings?.isRemovedFromTotalUnreadCount(default: item.mutedByDefault) {
            items.append(ActionItem(text: value ? strings().peerInfoActionUnmute : strings().peerInfoActionMute, color: item.accentColor, image: notificationIcon(isMuted: value), animation: value ? .menu_unmuted : .menu_mute, action: {
                arguments.toggleNotifications(value)
            }))
        }
        if peer.isSupergroup {
            items.append(ActionItem(text: strings().peerInfoActionBoostGroup, color: item.accentColor, image: theme.icons.profile_boost, animation: .menu_boost, action: {
                arguments.boosts(peer.groupAccess)
            }))
            markAnalytics(.boosts)
            if peer.groupAccess.canEditGroupInfo {
                items.append(ActionItem(text: strings().peerInfoActionAcrhivedStories, color: item.accentColor, image: theme.icons.profile_archive, animation: .menu_archive, action: {
                    arguments.archiveStories()
                }))
            }
        }
       
        
        
        if let cachedData = item.peerView.cachedData as? CachedChannelData, let peer = peer as? TelegramChannel {
            if peer.groupAccess.canMakeVoiceChat {
                let isLiveStream = peer.isChannel || peer.flags.contains(.isGigagroup)
                items.append(ActionItem(text: isLiveStream ? strings().peerInfoActionLiveStream : strings().peerInfoActionVoiceChat, color: item.accentColor, image: theme.icons.profile_voice_chat, animation: .menu_video_chat, action: {
                    arguments.makeVoiceChat(cachedData.activeCall, callJoinPeerId: cachedData.callJoinPeerId)
                }))
            }
        } else if let cachedData = item.peerView.cachedData as? CachedGroupData {
            if peer.groupAccess.canMakeVoiceChat {
                items.append(ActionItem(text: strings().peerInfoActionVoiceChat, color: item.accentColor, image: theme.icons.profile_voice_chat, animation: .menu_call, action: {
                    arguments.makeVoiceChat(cachedData.activeCall, callJoinPeerId: cachedData.callJoinPeerId)
                }))
            }
        }
        
        if let cachedData = item.peerView.cachedData as? CachedChannelData {
            if cachedData.statsDatacenterId > 0, cachedData.flags.contains(.canViewStats) {
                items.append(ActionItem(text: strings().peerInfoActionStatistics, color: item.accentColor, image: theme.icons.profile_stats, animation: .menu_statistics, action: {
                    arguments.stats(cachedData.statsDatacenterId)
                }))
                markAnalytics(.stats)
            } else if peer.isChannel, peer.isAdmin {
                items.append(ActionItem(text: strings().peerInfoActionStatistics, color: item.accentColor, image: theme.icons.profile_stats, animation: .menu_statistics, action: {
                    arguments.stats(0)
                }))
                markAnalytics(.stats)
            }
        }
        if access.canReport {
            items.append(ActionItem(text: strings().peerInfoActionReport, color: item.accentColor, image: theme.icons.profile_report, animation: .menu_report, destruct: false, action: arguments.report))
            markAnalytics(.report)
        }
        
        
        if let group = peer as? TelegramGroup {
            if case .Member = group.membership {
                items.append(ActionItem(text: strings().peerInfoActionLeave, color: item.accentColor, image: theme.icons.profile_leave, animation: .menu_leave, destruct: true, action: arguments.delete))
                markAnalytics(.leave)
            }
        } else if let group = peer as? TelegramChannel {
            if case .member = group.participationStatus {
                items.append(ActionItem(text: strings().peerInfoActionLeave, color: item.accentColor, image: theme.icons.profile_leave, animation: .menu_leave, destruct: true, action: arguments.delete))
                markAnalytics(.leave)
            }
        }
        if peer.isGroup || peer.isSupergroup || peer.isGigagroup, peer.groupAccess.isCreator {
            items.append(ActionItem(text: strings().peerInfoActionDeleteGroup, color: item.accentColor, image: theme.icons.profile_leave, animation: .menu_delete, destruct: true, action: {
                arguments.delete(force: true)
            }))
            markAnalytics(.delete)
        }
        
        
        
    } else if let peer = item.peer as? TelegramChannel, peer.isChannel, let arguments = item.arguments as? ChannelInfoArguments<Context> {
        
        
        if let monoforum = peer.linkedMonoforumId, !peer.isMonoForum {
            switch peer.participationStatus {
            case .member:
                items.append(ActionItem(text: strings().peerInfoActionMessage, color: item.accentColor, image: theme.icons.profile_message, animation: .menu_show_message, action: {
                    arguments.open_chat(monoforum)
                }))
            default:
                break
            }
            
        }
        
        if peer.participationStatus == .left {
            items.append(ActionItem(text: strings().peerInfoActionJoinChannel, color: item.accentColor, image: theme.icons.profile_join_channel, animation: .menu_channel, action: {
                arguments.join_channel()
            }))
        } else if peer.participationStatus == .member {
            items.append(ActionItem(text: strings().peerInfoActionOpenChannel, color: item.accentColor, image: theme.icons.profile_join_channel, animation: .menu_channel, action: {
                arguments.open_channel()
            }))
        }
        
        if let value = item.peerView.notificationSettings?.isRemovedFromTotalUnreadCount(default: item.mutedByDefault) {
            items.append(ActionItem(text: value ? strings().peerInfoActionUnmute : strings().peerInfoActionMute, color: item.accentColor, image: notificationIcon(isMuted: value), animation: value ? .menu_unmuted : .menu_mute, action: {
                arguments.toggleNotifications(value)
            }))
        }
        
        
        
        if let cachedData = item.peerView.cachedData as? CachedChannelData {
                        
            if cachedData.flags.contains(.starGiftsAvailable) {
                items.append(ActionItem(text: strings().peerInfoActionSendGift, color: item.accentColor, image: theme.icons.profile_share, animation: .menu_gift, action: arguments.giftPremium))
            }
            
            switch cachedData.linkedDiscussionPeerId {
            case let .known(peerId):
                if let peerId = peerId {
                    items.append(ActionItem(text: strings().peerInfoActionDiscussion, color: item.accentColor, image: theme.icons.profile_message, animation: .menu_show_message, action: { [weak arguments] in
                        arguments?.peerChat(peerId)
                    }))
                }
            default:
                break
            }
            
            if cachedData.statsDatacenterId > 0, cachedData.flags.contains(.canViewStats) {
                items.append(ActionItem(text: strings().peerInfoActionStatistics, color: item.accentColor, image: theme.icons.profile_stats, animation: .menu_statistics, action: {
                    arguments.stats(cachedData.statsDatacenterId, monetization: cachedData.flags.contains(.canViewRevenue), stars: cachedData.flags.contains(.canViewStarsRevenue))
                }))
                markAnalytics(.stats)
            }
        }
        if let cachedData = item.peerView.cachedData as? CachedChannelData {
            if peer.groupAccess.canMakeVoiceChat {
                let isLiveStream = peer.isChannel || peer.flags.contains(.isGigagroup)
                items.append(ActionItem(text: isLiveStream ? strings().peerInfoActionLiveStream : strings().peerInfoActionVoiceChat, color: item.accentColor, image: theme.icons.profile_voice_chat, animation: .menu_video_chat, action: {
                    arguments.makeVoiceChat(cachedData.activeCall, callJoinPeerId: cachedData.callJoinPeerId)
                }))
            }
        }
        
        items.append(ActionItem(text: strings().peerInfoActionBoostChannel, color: item.accentColor, image: theme.icons.profile_boost, animation: .menu_boost, action: {
            arguments.boosts(peer.groupAccess)
        }))
        markAnalytics(.boosts)
        
        if peer.groupAccess.canEditGroupInfo {
            
            items.append(ActionItem(text: strings().peerInfoActionAcrhivedStories, color: item.accentColor, image: theme.icons.profile_archive, animation: .menu_archive, action: {
                arguments.archiveStories()
            }))
        }
        
        if let address = peer.addressName, !address.isEmpty {
            items.append(ActionItem(text: strings().peerInfoActionShare, color: item.accentColor, image: theme.icons.profile_share, animation: .menu_share, action: arguments.share))
            markAnalytics(.share)
        }
    
        if peer.groupAccess.canReport {
            items.append(ActionItem(text: strings().peerInfoActionReport, color: item.accentColor, image: theme.icons.profile_report, animation: .menu_report, action: arguments.report))
            markAnalytics(.report)
        }
        
        switch peer.participationStatus {
        case .member:
            items.append(ActionItem(text: strings().peerInfoActionLeave, color: item.accentColor, image: theme.icons.profile_leave, animation: .menu_leave, destruct: true, action: arguments.delete))
            markAnalytics(.leave)
        default:
            break
        }
    } else if let arguments = item.arguments as? TopicInfoArguments<Context>, let data = arguments.threadData {
        
        let value = data.notificationSettings.isMuted
        
        items.append(ActionItem(text: value ? strings().peerInfoActionUnmute : strings().peerInfoActionMute, color: item.accentColor, image: notificationIcon(isMuted: value), animation: .menu_mute, action: {
            arguments.toggleNotifications(value)
        }))
        
        items.append(ActionItem(text: strings().peerInfoActionShare, color: item.accentColor, image: theme.icons.profile_share, animation: .menu_share, action: arguments.share))
        markAnalytics(.share)

    }
    
    let translationHidden: Bool
    switch item.peerView.cachedData {
    case let data as CachedUserData:
        translationHidden = data.flags.contains(.translationHidden)
    case let data as CachedGroupData:
        translationHidden = data.flags.contains(.translationHidden)
    case let data as CachedChannelData:
        translationHidden = data.flags.contains(.translationHidden)
    default:
        translationHidden = false
    }

    if translationHidden, item.threadId == nil, item.peerView.peerId.namespace != Namespaces.Peer.SecretChat,
       item.context.sharedContext.baseSettings.translateChats {
        let action = ActionItem(text: strings().peerInfoTranslate, color: item.accentColor, image: theme.icons.profile_translate, animation: .menu_translate, action: { [weak item] in
            item?.arguments.enableTranslate()
        })
        if let index = items.firstIndex(where: { $0.destruct }) {
            items.insert(action, at: index)
        } else {
            items.append(action)
        }
    }

    var primaryCount = rowItemsCount
    if item.usesProfileLayout, let peer = item.peer, peer.id != item.context.peerId {
        let hasChatSearch = item.arguments.openedFromChat || peer is TelegramGroup || peer is TelegramChannel
        if hasChatSearch {
            items.append(ActionItem(text: strings().contextMenuSearch, color: item.accentColor, image: theme.icons.profile_search, animation: .menu_search, action: item.arguments.searchChat))
        }

        var order: [LocalAnimatedSticker]
        if peer is TelegramUser {
            order = [.menu_show_message, .menu_call, .menu_video_call, .menu_mute, .menu_search]
            if peer.isBot, (item.peerView.cachedData as? CachedUserData)?.isBlocked == false {
                order.append(.menu_restrict)
            }
        } else {
            order = [.menu_video_chat, .menu_call, .menu_show_message, .menu_mute, .menu_unmuted, .menu_search]
            if let channel = peer as? TelegramChannel {
                if channel.isChannel, channel.linkedMonoforumId == nil {
                    order.removeAll(where: { $0 == .menu_show_message })
                    order.insert(.menu_show_message, at: 4)
                }
                if channel.adminRights == nil, !channel.flags.contains(.isCreator) {
                    order.append(.menu_leave)
                }
            }
        }

        var ordered: [ActionItem] = []
        for key in order {
            if let index = items.firstIndex(where: { $0.animation == key }) {
                ordered.append(items.remove(at: index))
            }
        }
        primaryCount = min(ordered.count, items.isEmpty && ordered.count <= rowItemsCount ? rowItemsCount : rowItemsCount - 1)
        items.insert(contentsOf: ordered, at: 0)
    } else if items.count > rowItemsCount {
        primaryCount = rowItemsCount - 1
    }

    if items.count > primaryCount {
        var subItems:[SubActionItem] = []
        let analyticsScreen: AnalyticsScreen = item.threadId != nil ? .peerInfoTopic : .peerInfo
        while items.count > primaryCount {
            let item = items.removeLast()
            let action: () -> Void
            if let analyticsItem = analyticsItems[ObjectIdentifier(item)] {
                let original = item.action
                action = {
                    Analytics.shared.send(AnalyticsEvents.menuSelect(peerInfoMore: analyticsItem, screen: analyticsScreen))
                    original()
                }
            } else {
                action = item.action
            }
            subItems.insert(SubActionItem(text: item.text, animation: item.animation, destruct: item.destruct, action: action), at: 0)
        }
        if !subItems.isEmpty {
            items.append(ActionItem(text: strings().peerInfoActionMore, color: item.accentColor, image: theme.icons.profile_more, animation: .menu_plus, action: { }, subItems: subItems))
        }
    }
    
    return items
}

class PeerInfoHeadItem<Context: AccountContextProtocol>: GeneralRowItem {
    var usesCompactDetachedHeader: Bool {
        return context.isExternal && !editing && table?.window?.styleMask.contains(.fullScreen) != true && DetachedWindowHeaderLayout.usesCompactLayout(width: width)
    }

    override var inset: NSEdgeInsets {
        return usesCompactDetachedHeader ? NSEdgeInsets() : super.inset
    }

    override var blockWidth: CGFloat {
        return usesCompactDetachedHeader ? width : super.blockWidth
    }

    override var height: CGFloat {
        if usesProfileLayout {
            let cardTop = profileHeaderStack.actionsY + (peer?.id == context.peerId ? 20 : 99)
            return cardTop + inset.top + inset.bottom - PeerInfoView<Context>.profileSectionSpacing
        }
        if usesProfileEditLayout {
            return collapsedAvatarTop + photoDimension + inset.top + inset.bottom + 8
        }
        return legacyHeight
    }

    var usesProfileLayout: Bool {
        return !editing && threadId == nil
    }

    var usesProfileEditLayout: Bool {
        return editing && threadId == nil && Self.usesContactEditor(for: peerView)
    }

    var usesProfileCover: Bool {
        return usesProfileLayout || usesProfileEditLayout
    }

    static func usesContactEditor(for view: PeerView) -> Bool {
        return view.peerIsContact && (peerViewMainPeer(view) as? TelegramUser)?.isBot == false
    }

    fileprivate var collapsedAvatarTop: CGFloat {
        return usesProfileCover ? PeerInfoView<Context>.navigationHeight / 2 - 10 - inset.top : 20
    }

    fileprivate var profileBandWidth: CGFloat {
        return min(width, 706)
    }

    private var collapsedProfileStatusCenterY: CGFloat {
        return PeerInfoView<Context>.navigationHeight / 2 + 165 + profileNameExtraHeight - inset.top
    }

    var profileHeaderStack: PeerInfoHeaderStack {
        return PeerInfoHeaderStack(
            collapsedStatusCenterY: collapsedProfileStatusCenterY,
            expandedPhotoHeight: isAvatarExpanded ? expandedAvatarHeight : nil,
            extraNameHeight: profileNameExtraHeight,
            hasMusic: hasProfileStrip,
            hasBalance: walletBalance != nil
        )
    }

    private var profileNameExtraHeight: CGFloat {
        return nameLayout.numberOfLines > 1 ? 22 : 0
    }

    var canPinProfileIdentity: Bool {
        return usesProfileLayout && !isAvatarExpanded
    }

    var profileMorphAvatar: (view: NSView, cornerRadius: CGFloat)? {
        guard canPinProfileIdentity, let avatar = (view as? PeerInfoHeadView<Context>)?.morphAvatar else {
            return nil
        }
        return (avatar, isForum ? avatar.frame.height / 3 : avatar.frame.height / 2)
    }

    private var legacyHeight: CGFloat {
        let insets = self.viewType.innerInset
        var height: CGFloat = 0
        
        if !editing {
            height = photoDimension + insets.bottom + nameLayout.layoutSize.height + statusLayout.layoutSize.height + insets.bottom
            
            if walletBalance != nil {
                height += PeerInfoBalanceView.spacing + PeerInfoBalanceView.height
            }
            if !items.isEmpty {
                let maxActionSize: NSSize = items.max(by: { $0.size.height < $1.size.height })!.size
                height += maxActionSize.height + insets.top
            }
            if self.threadId != nil {
                height += 50
            }
        } else {
            height = photoDimension
        }
        if nameColor != nil || editing {
            height += 20
        }
        if hasProfileStrip {
            height += PeerInfoMusicView.height(colorful: nameColor != nil)
            if nameColor == nil {
                height += 20
            }
        }
        height += 20
        return height
    }
    
    var peerColor: NSColor {
        if let nameColor = nameColor, threadId == nil, !editing {
            return context.peerNameColors.getProfile(nameColor).filtered(theme.contentFilter).main
        } else {
            return NSColor(0xffffff, 0)
        }
    }
    
    var profileEmojiColor: NSColor {
        
        if let emojiStatus = peer?.emojiStatus {
            switch emojiStatus.content {
            case let .starGift(_, _, _, _, _, _, _, patternColor, _):
                if backgroundGradient.last!.lightness >= 0.2 {
                    return theme.contentFilter.apply(NSColor(UInt32(patternColor))).withAlphaComponent(0.5)
                } else {
                    return theme.contentFilter.apply(NSColor(UInt32(patternColor)))
                }
            default:
                break
            }
        }
        
        let color: NSColor
        
        if let nameColor = nameColor, usesProfileCover {
            color = context.peerNameColors.getProfile(nameColor).filtered(theme.contentFilter).main
        } else {
            color = theme.colors.text
        }
        if color.lightness >= 0.2 {
            return color.withAlphaComponent(0.5)
        } else {
            return color
        }
    }
    var backgroundGradient: [NSColor] {
        return Self.profileGradient(for: peer, context: context, includesNameColor: usesProfileCover, dark: theme.colors.isDark)
    }

    static func profileGradient(for peer: Peer?, context: Context, includesNameColor: Bool = true, dark: Bool = false) -> [NSColor] {
        if let emojiStatus = peer?.emojiStatus {
            switch emojiStatus.content {
            case let .starGift(_, _, _, _, _, innerColor, outerColor, _, _):
                return [theme.contentFilter.apply(NSColor(UInt32(innerColor))), theme.contentFilter.apply(NSColor(UInt32(outerColor)))]
            default:
                break
            }
        }
        if includesNameColor, let nameColor = nameColor(peer) {
            let colors = context.peerNameColors.getProfile(nameColor, dark: dark, fallbackToRawColor: false).filtered(theme.contentFilter)
            return [colors.secondary ?? colors.main, colors.main]
        } else {
            return [NSColor(0xffffff, 0), NSColor(0xffffff, 0)]
        }
    }
    
    var patternDarkensCover: Bool {
        if let emojiStatus = peer?.emojiStatus, case .starGift = emojiStatus.content {
            return false
        }
        return nameColor != nil && usesProfileCover
    }
    
    var hasBackgroundGradient: Bool {
        if let emojiStatus = peer?.emojiStatus {
            switch emojiStatus.content {
            case .starGift:
                return true
            default:
                break
            }
        }
        if nameColor != nil, usesProfileCover {
            return true
        } else {
            return false
        }
    }
    
    var actionColor: NSColor {
        guard let nameColor = nameColor, threadId == nil, !editing else {
            return theme.colors.background
        }
        let base: NSColor
        if let emojiStatus = peer?.emojiStatus, case let .starGift(_, _, _, _, _, innerColor, outerColor, _, _) = emojiStatus.content {
            let inner = theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: innerColor)))
            let outer = theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: outerColor)))
            base = outer.interpolateTo(inner, fraction: 0.1) ?? outer
        } else {
            base = context.peerNameColors.getProfile(nameColor).filtered(theme.contentFilter).main
        }
        return profileButtonColor(over: base, isDark: theme.colors.isDark)
    }
    
    var navigationButtonColor: NSColor? {
        if isAvatarExpanded {
            return NSColor.black.withAlphaComponent(0.3)
        }
        guard let nameColor = nameColor, threadId == nil, !editing else {
            return nil
        }
        if let emojiStatus = peer?.emojiStatus, case .starGift = emojiStatus.content {
            return actionColor
        }
        let colors = context.peerNameColors.getProfile(nameColor).filtered(theme.contentFilter)
        let outer = colors.secondary ?? colors.main
        return profileButtonColor(over: outer.interpolateTo(colors.main, fraction: 0.1) ?? outer, isDark: theme.colors.isDark)
    }
    
    var headerContainerView: NSView? {
        return (view as? GeneralContainableRowView)?.containerView
    }
    
    var giftStatusTitle: String? {
        if threadId == nil, !editing, let emojiStatus = peer?.emojiStatus, case let .starGift(_, _, title, _, _, _, _, _, _) = emojiStatus.content {
            return title
        }
        return nil
    }
    
    var giftTooltipColor: NSColor {
        let main: NSColor
        if let emojiStatus = peer?.emojiStatus, case let .starGift(_, _, _, _, _, innerColor, _, _, _) = emojiStatus.content {
            main = theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: innerColor)))
        } else if let nameColor = nameColor {
            main = context.peerNameColors.getProfile(nameColor).filtered(theme.contentFilter).main
        } else {
            return actionColor
        }
        let boosted = main.withMultiplied(hue: 1, saturation: 2.2, brightness: 1.5).usingColorSpace(.sRGB) ?? main
        let secondary = boosted.interpolateTo(NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), fraction: 0.6) ?? boosted
        return secondary.interpolateTo(actionColor, fraction: 0.5) ?? secondary
    }
    
    var accentColor: NSColor {
        if nameColor != nil, threadId == nil {
            return .white
        } else {
            return theme.colors.accent
        }
    }
    var textColor: NSColor {
        return PeerInfoHeadItem.textColor(peer, threadId: threadId, context: context)
    }
    var grayTextColor: NSColor {
        return PeerInfoHeadItem.grayTextColor(peer, threadId: threadId, context: context)
    }
    
    var nameColor: PeerNameColor? {
        return PeerInfoHeadItem.nameColor(peer)
    }
    
    static func nameColor(_ peer: Peer?) -> PeerNameColor? {
        if let emojiStatus = peer?.emojiStatus {
            switch emojiStatus.content {
            case let .starGift(_, _, _, _, _, innerColor, _, _, _):
                return .other(innerColor)
            default:
                break
            }
        }
        return peer?.profileColor
    }
    static func textColor(_ peer: Peer?, threadId: Int64?, context: Context) -> NSColor {
        if PeerInfoHeadItem.nameColor(peer) != nil, threadId == nil {
            return .white
        } else {
            return theme.colors.text
        }
    }
    static func grayTextColor(_ peer: Peer?, threadId: Int64?, context: Context) -> NSColor {
        if PeerInfoHeadItem.nameColor(peer) != nil, threadId == nil {
            if let emojiStatus = peer?.emojiStatus, case let .starGift(_, _, _, _, _, _, _, _, textColor) = emojiStatus.content {
                return theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: textColor))).withAlphaComponent(0.75)
            }
            return NSColor.white.withAlphaComponent(0.6)
        } else {
            if threadId != nil {
                return theme.colors.accent
            } else {
                return theme.colors.grayText
            }
        }
    }
    
    fileprivate var photoDimension:CGFloat {
        return self.threadData != nil ? 60 : 120
    }
    
    
    fileprivate var statusLayout: TextViewLayout
    fileprivate var nameLayout: TextViewLayout
    
    
    var effectivePeer: Peer? {
        return threadPeer?._asPeer() ?? peer
    }
    
    let context: Context
    let peer:Peer?
    let hideEmojiStatus: Bool
    let threadPeer: EnginePeer?
    let isVerified: Bool
    let isPremium: Bool
    let isScam: Bool
    let isFake: Bool
    let isMuted: Bool
    let mutedByDefault: Bool
    let peerView:PeerView
    let hasLiveStream: Bool
    
    let musicFile: TelegramMediaFile?
    let walletBalance: Int64?

    var hasProfileStrip: Bool {
        return !editing && musicFile != nil
    }
    
    let rating: TelegramStarRating?
    
    var result:PeerStatusStringResult {
        didSet {
            if !oldValue.title.isEqual(to: result.title) {
                nameLayout = TextViewLayout(result.title, maximumNumberOfLines: !editing && threadId == nil ? 2 : 1, alignment: .center)
                nameLayout.interactions = LinkHooks.shared.globalLinkExecutor()
            }
            if !oldValue.status.isEqual(to: result.status) {
                statusLayout = TextViewLayout(result.status, maximumNumberOfLines: 1, alwaysStaticItems: true)
            }
        }
    }
    
    private(set) fileprivate var items: [ActionItem] = []
    
    private let fetchPeerAvatar = DisposableSet()
    private let onlineMemberCountDisposable = MetaDisposable()
    
    fileprivate let editing: Bool
    fileprivate let updatingPhotoState:PeerInfoUpdatingPhotoState?
    fileprivate let updatePhoto:(NSImage?, Control?)->Void
    fileprivate let arguments: PeerInfoArguments<Context>
    fileprivate let threadData: MessageHistoryThreadData?
    fileprivate let threadId: Int64?
    fileprivate let stories: PeerExpiringStoryListContext.State?
    fileprivate let avatarStoryComponent: AvatarStoryIndicatorComponent?
    let canEditPhoto: Bool
    
    var statusIsHidden: Bool {
        if let presence = peerView.peerPresences[arguments.peerId] as? TelegramUserPresence {
            switch presence.status {
            case let .lastMonth(isHidden), let .lastWeek(isHidden), let .recently(isHidden):
                return isHidden
            default:
                return false
            }
        }
        return false
    }
    
    
    let peerPhotosDisposable = MetaDisposable()
    
    let giftsContext: ProfileGiftsContext?
    let profileSavedMusic: ProfileSavedMusicContext?
    let savedMusic: ProfileSavedMusicContext.State?
    
    var photos: [TelegramPeerPhoto] = []

    fileprivate var canExpandAvatar: Bool {
        return !editing && threadId == nil && !isTopic && peer?.largeProfileImage != nil && (stories?.items.isEmpty ?? true)
    }

    var isAvatarExpanded: Bool {
        get {
            return arguments.isAvatarExpanded && canExpandAvatar
        }
        set {
            arguments.isAvatarExpanded = newValue
        }
    }

    fileprivate var expandedAvatarHeight: CGFloat {
        var height = floor(blockWidth * 0.75)
        if let tableHeight = table?.frame.height, tableHeight > 0 {
            height = min(height, floor(tableHeight * 0.6))
        }
        return max(height, collapsedProfileStatusCenterY + 39)
    }

    fileprivate var effectiveNameLayout: TextViewLayout {
        return isAvatarExpanded ? overlayTextLayout(nameLayout, color: .white) : nameLayout
    }

    fileprivate var effectiveStatusLayout: TextViewLayout {
        return isAvatarExpanded && !colorfulProfile ? overlayTextLayout(statusLayout, color: NSColor.white.withAlphaComponent(0.8), alwaysStaticItems: true) : statusLayout
    }
    init(_ initialSize:NSSize, stableId:AnyHashable, context: Context, arguments: PeerInfoArguments<Context>, peerView:PeerView, threadData: MessageHistoryThreadData?, threadId: Int64?, stories: PeerExpiringStoryListContext.State? = nil, viewType: GeneralViewType, editing: Bool, updatingPhotoState:PeerInfoUpdatingPhotoState? = nil, updatePhoto:@escaping(NSImage?, Control?)->Void = { _, _ in }, giftsContext: ProfileGiftsContext? = nil, threadPeer: EnginePeer? = nil, savedMusic: ProfileSavedMusicContext.State? = nil, profileSavedMusic: ProfileSavedMusicContext? = nil, isAgent: Bool = false, mutedByDefault: Bool = false) {
        var peer = peerInfoMainPeer(peerView, context: context)
        let hideEmojiStatus = (peerView.cachedData as? CachedUserData)?.isSuspiciousPeer == true
        self.hideEmojiStatus = hideEmojiStatus
        if hideEmojiStatus, let user = peer as? TelegramUser {
            peer = user.withUpdatedEmojiStatus(nil)
        }
        self.peer = peer
        self.threadPeer = threadPeer
        self.threadData = threadData
        self.peerView = peerView
        self.context = context
        self.editing = editing
        self.threadId = threadId
        self.giftsContext = giftsContext
        self.arguments = arguments
        self.stories = stories
        self.savedMusic = savedMusic
        self.profileSavedMusic = profileSavedMusic
        self.isVerified = peer?.isVerified ?? false
        self.isPremium = peer?.isPremium ?? false
        self.isScam = peer?.isScam ?? false
        self.isFake = peer?.isFake ?? false
        self.mutedByDefault = mutedByDefault
        self.isMuted = peerView.notificationSettings?.isRemovedFromTotalUnreadCount(default: mutedByDefault) ?? false
        self.updatingPhotoState = updatingPhotoState
        self.updatePhoto = updatePhoto
        
        let cachedMusic = (peerView.cachedData as? CachedUserData)?.savedMusic
        self.musicFile = !editing && profileSavedMusic != nil
            ? savedMusic?.files.first ?? (savedMusic == nil || savedMusic?.dataState == .loading ? cachedMusic : nil)
            : nil

        if #available(macOS 10.15, *), !editing, threadId == nil, peer is TelegramUser, peerView.peerId.namespace == Namespaces.Peer.CloudUser,
           let walletHooks = PeerInfoUIHooks.shared.wallet as? PeerInfoWalletHooks, walletHooks.hasWallet(context),
           let walletCard = (peerView.cachedData as? CachedUserData)?.walletCard, walletCard.balance >= 100_000_000 {
            self.walletBalance = walletCard.balance
        } else {
            self.walletBalance = nil
        }
        
        self.rating = (peerView.cachedData as? CachedUserData)?.starRating
        
        if let storyState = stories, !storyState.items.isEmpty {
            
            let colors: AvatarStoryIndicatorComponent.ActiveColors
            if let profileColor = peer?.profileColor {
                let color = context.peerNameColors.getProfile(profileColor).filtered(theme.contentFilter)
                let values: [NSColor] = [color.main.lighter(), color.secondary ?? color.main.lighter().withAlphaComponent(0.8)]
                colors = .init(basic: values, close: values, stream: [NSColor(rgb: 0xFF3777), NSColor(rgb: 0xFF2D55)])
            } else {
                colors = .default
            }
            
            let compoment = AvatarStoryIndicatorComponent(state: storyState, presentation: theme, activeColors: colors, isRoundedRect: peer.map({ TelegramUtilsHooks.shared.peerIsForum($0) }) == true)
            self.avatarStoryComponent = compoment
            
            self.hasLiveStream = storyState.hasLiveItems
           
        } else {
            self.avatarStoryComponent = nil
            self.hasLiveStream = false
        }
        
        let canEditPhoto: Bool
        if let peer = peer as? TelegramUser {
            if peerView.peerIsContact {
                canEditPhoto = peer.photo.isEmpty
            } else if let botInfo = peer.botInfo {
                canEditPhoto = botInfo.flags.contains(.canEdit) 
            } else {
                canEditPhoto = false
            }
        } else if let _ = peer as? TelegramSecretChat {
            canEditPhoto = false
        } else if let peer = peer as? TelegramGroup {
            canEditPhoto = peer.groupAccess.canEditGroupInfo
        } else if let peer = peer as? TelegramChannel {
            canEditPhoto = peer.groupAccess.canEditGroupInfo
        } else {
            canEditPhoto = false
        }
        
        self.canEditPhoto = canEditPhoto && editing
        
        if let peer = peer, threadData == nil {
            if let peerReference = PeerReference(peer) {
                if let largeProfileImage = peer.largeProfileImage {
                    fetchPeerAvatar.add(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .peer(peer.id), userContentType: .avatar, reference: .avatar(peer: peerReference, resource: largeProfileImage.resource)).start())
                }
                if let smallProfileImage = peer.smallProfileImage {
                    fetchPeerAvatar.add(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .peer(peer.id), userContentType: .avatar, reference: .avatar(peer: peerReference, resource: smallProfileImage.resource)).start())
                }
            }
        }
        var result = stringStatus(for: peerView, context: context, theme: PeerStatusStringTheme(titleFont: .medium(.huge), titleColor: PeerInfoHeadItem.textColor(peer, threadId: threadId, context: context), statusFont: threadId != nil ? .medium(.text) : .normal(.text), statusColor: PeerInfoHeadItem.grayTextColor(peer, threadId: threadId, context: context), highlightIfActivity: false), expanded: true)
        
        
        
        if isAgent {
            result = result.withUpdatedStatus(strings().peerInfoHeadItemAI)
        }
        if let threadData = threadData {
            if let peer = peerViewMonoforumMainPeer(peerView), let threadPeer {
                result = result
                    .withUpdatedTitle(peer.displayTitle)
                    .withUpdatedStatus(threadPeer._asPeer().displayTitle)
            } else {
                result = result
                    .withUpdatedTitle(threadData.info.title)
                    .withUpdatedStatus(peer?.displayTitle ?? "")
            }
        }
        if peerView.peerIsContact, let user = peer as? TelegramUser, user.photo.contains(where: { $0.isPersonal }) {
            result = result.withUpdatedStatus(result.status.string + " \(strings().bullet) " + strings().userInfoSetByYou)
        }
        
        self.result = result
        
        
        nameLayout = TextViewLayout(result.title, maximumNumberOfLines: !editing && threadId == nil ? 2 : 1, alignment: .center)
        statusLayout = TextViewLayout(result.status, maximumNumberOfLines: 1, alignment: threadData != nil ? .center : .left, alwaysStaticItems: true)
        
        
        super.init(initialSize, stableId: stableId, viewType: viewType, inset: NSEdgeInsets(left: 8, right: 8, top: 8))
        
        _ = self.makeSize(initialSize.width, oldWidth: 0)
        
        if let cachedData = peerView.cachedData as? CachedChannelData, threadData == nil, let peer = peer, peer.isGroup || peer.isSupergroup || peer.isGigagroup {
            let onlineMemberCount: Signal<(total: Int32?, recent: Int32)?, NoError>
            if (cachedData.participantsSummary.memberCount ?? 0) > 200 {
                onlineMemberCount = context.peerChannelMemberCategoriesContextsManager.recentOnline(peerId: peerView.peerId) |> map { value -> (total: Int32?, recent: Int32)? in (total: nil, recent: value) } |> deliverOnMainQueue
            } else {
                onlineMemberCount = context.peerChannelMemberCategoriesContextsManager.recentOnlineSmallCounts(peerId: peerView.peerId) |> map { value -> (total: Int32?, recent: Int32)? in (total: value.total, recent: value.recent) } |> deliverOnMainQueue
            }
            self.onlineMemberCountDisposable.set(onlineMemberCount.start(next: { [weak self] count in
                guard let `self` = self else {
                    return
                }
                let result = stringStatus(for: peerView, context: context, theme: PeerStatusStringTheme(titleFont: .medium(.huge), titleColor: PeerInfoHeadItem.textColor(peer, threadId: threadId, context: context), statusFont: threadId != nil ? .medium(.text) : .normal(.text), statusColor: PeerInfoHeadItem.grayTextColor(peer, threadId: threadId, context: context), highlightIfActivity: false), onlineMemberCount: count?.recent, memberCount: count?.total)

                if result != self.result {
                    self.result = result
                    _ = self.makeSize(self.width, oldWidth: 0)
                    self.noteHeightOfRow(animated: true)
                    (self.table?.superview as? PeerInfoView<Context>)?.refreshProfileIdentity(for: self)
                }
            }))
        }
        
        
        if let peer = peer, threadData == nil, peer.hasVideo {
            self.photos = syncPeerPhotos(peerId: peer.id).map { $0.value }
            let signal = peerPhotos(context: context, peerId: peer.id) |> deliverOnMainQueue
            var first: Bool = true
            peerPhotosDisposable.set(signal.start(next: { [weak self] photos in
                let photos = photos.map { $0.value }
                if self?.photos != photos {
                    self?.photos = photos
                    if !first {
                        self?.noteHeightOfRow(animated: true)
                    }
                    first = false
                }
            }))
        }
    }
    
    func showStatusUnlocker() {
        if let peer = peer {
            showModal(with: PremiumShowStatusController(context: context, peer: .init(peer), source: .status), for: context.window)
        }
    }
    
    func previewRatig() {
        if let rating, let peer {
            showModal(with: PeerRatingModalController(context: context, peer: peer, rating: rating, pendingRating: (peerView.cachedData as? CachedUserData)?.pendingStarRating), for: context.window)
        }
    }
    
    func openProfileMusic() {
        
        guard let profileSavedMusic, let savedMusic, let musicFile, let peer = self.peer.flatMap(EnginePeer.init) else {
            return
        }
        
        if let active = PeerInfoUIHooks.shared.activeProfileMusic(context, peer.id) {
            PeerInfoUIHooks.shared.showProfileMusicPlayerList(context, peer, active.playing ?? musicFile, active.state, active.context)
            return
        }
        
        let controller = APProfileSavedController(context: context, peer: peer, profileMusicContext: profileSavedMusic, baseRate: FastSettings.playingRate, volume: FastSettings.volumeRate)
        
        PeerInfoUIHooks.shared.showInlineAudioPlayer(controller, context, self.table, nil)

        controller.start()
        
        PeerInfoUIHooks.shared.showProfileMusicPlayerList(context, peer, musicFile, savedMusic, profileSavedMusic)
        
    }

    func openWalletBalance(morphSource: (() -> NSView?)? = nil) {
        if #available(macOS 10.15, *), let peer {
            PeerInfoUIHooks.shared.walletHooks.showPeerBalanceObserved(context, peer, morphSource, analyticsContext: arguments.captureAnalyticsContext())
        }
    }
    
    var colorfulProfile: Bool {
        if let _ = nameColor {
            return true
        } else {
            return false
        }
    }
   
    var isForum: Bool {
        return self.peer.map({ TelegramUtilsHooks.shared.peerIsForum($0) }) == true
    }
    var isTopic: Bool {
        return self.isForum && threadData != nil
    }
    
    func openPeerStory() {
        if let peerId = self.peer?.id {
            let table = self.table
            self.arguments.openStory(.init(peerId: peerId, id: nil, messageId: nil, takeControl: { [weak table] peerId, _, _ in
                var view: NSView?
                table?.enumerateItems(with: { item in
                    if let item = item as? PeerInfoHeadItem, item.peer?.id == peerId {
                        view = item.takeControl()
                    }
                    return view == nil
                })
                return view
            }, setProgress: { [weak self] signal in
                self?.setOpenProgress(signal)
            }))
        }
    }
    
    private func takeControl() -> NSView? {
        if let view = self.view as? PeerInfoHeadView<Context> {
            return view.takeControl()
        }
        return nil
    }
    private func setOpenProgress(_ signal:Signal<Never, NoError>) {
        if let view = self.view as? PeerInfoHeadView<Context> {
            view.setOpenProgress(signal)
        }
    }
    
    deinit {
        fetchPeerAvatar.dispose()
        onlineMemberCountDisposable.dispose()
    }

    override var accessibilityLabel: String? {
        let name = TGUIKitAccessibility.spokenText(nameLayout.attributedString)
        if !name.isEmpty {
            return name
        }
        return effectivePeer?.displayTitle
    }
    
    override var accessibilityValue: String? {
        let status = TGUIKitAccessibility.spokenText(statusLayout.attributedString)
        return status.isEmpty ? nil : status
    }
    
    override func viewClass() -> AnyClass {
        return PeerInfoHeadView<Context>.self
    }
    
    override func makeSize(_ width: CGFloat, oldWidth:CGFloat) -> Bool {
        let success = super.makeSize(width, oldWidth: oldWidth)
        
        self.items = editing ? [] : actionItems(item: self, width: blockWidth, theme: theme)
        var textWidth = usesProfileLayout ? min(profileBandWidth, blockWidth + 16) - 48 : blockWidth - viewType.innerInset.right - viewType.innerInset.left - 10
        if let peer = peer, let controlSize = PremiumStatusControl.controlSize(peer, true, left: false) {
            textWidth -= (controlSize.width + 5)
        }
        if let peer = peer, let controlSize = PremiumStatusControl.controlSize(peer, true, left: true) {
            textWidth -= (controlSize.width + 5)
        }
        nameLayout.measure(width: max(1, textWidth))
        statusLayout.measure(width: max(1, textWidth))
        
        if let _ = threadData {
            statusLayout.generateAutoBlock(backgroundColor: theme.colors.accent.withAlphaComponent(0.2))
        }
        

        return success
    }

    
    func openNavigationTopics() {
        if let peer = peer, isTopic {
            ForumUI.open(peer.id, addition: true, context: context)
        }
    }
    
    var stateText: String? {
        if isScam {
            return strings().peerInfoScamWarning
        } else if isFake {
            return strings().peerInfoFakeWarning
        } else if isVerified {
            return strings().peerInfoVerifiedTooltip
        } else if isPremium {
            return strings().peerInfoPremiumTooltip
        }
        return nil
    }
    

    
    fileprivate var nameSize: NSSize {
        var stateHeight: CGFloat = 0
        if let peer = peer, let size = PremiumStatusControl.controlSize(peer, true, left: false) {
            stateHeight = max(size.height + 4, nameLayout.layoutSize.height)
        } else {
            stateHeight = nameLayout.layoutSize.height
        }
        var width = nameLayout.layoutSize.width
        if let peer = peer, let size = PremiumStatusControl.controlSize(peer, true, left: false)  {
            width += size.width + 5
        }
        if let peer = peer, let size = PremiumStatusControl.controlSize(peer, true, left: true)  {
            width += size.width + 5
        }
        return NSMakeSize(width, stateHeight)
    }
    
}





private func overlayTextLayout(_ layout: TextViewLayout, color: NSColor, alignment: NSTextAlignment = .left, alwaysStaticItems: Bool = false) -> TextViewLayout {
    let attributed = NSMutableAttributedString(attributedString: layout.attributedString)
    attributed.addAttribute(.foregroundColor, value: color, range: NSMakeRange(0, attributed.length))
    let result = TextViewLayout(attributed, maximumNumberOfLines: layout.maximumNumberOfLines, alignment: alignment, alwaysStaticItems: alwaysStaticItems)
    result.interactions = layout.interactions
    result.measure(width: layout.layoutSize.width + 1)
    return result
}

private func expandedPhotoBlur(path: String) -> CGImage? {
    guard let data = MediaBoxContent.read(path: path), let source = remoteImageSourceCreateWithData(data as CFData, nil) else {
        return nil
    }
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 320]
    guard let image = remoteImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary), image.width > 10 else {
        return nil
    }
    return expandedPhotoBlur(image)
}

func expandedPhotoBlurHeight(for photoHeight: CGFloat) -> CGFloat {
    return photoHeight + ceil(photoHeight * 0.14)
}

func expandedPhotoBlur(_ image: CGImage) -> CGImage? {
    let width = image.width
    let height = image.height
    let outputWidth = width * 2
    let outputHeight = Int(expandedPhotoBlurHeight(for: CGFloat(height)))
    guard width > 0, height > 0, let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB), let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else {
        return nil
    }
    let pixelBytes = 16
    let rowBytes = outputWidth * pixelBytes
    let floatInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    guard let canvas = CGContext(data: nil, width: outputWidth, height: outputHeight, bitsPerComponent: 32, bytesPerRow: rowBytes, space: linear, bitmapInfo: floatInfo), let raw = canvas.data else {
        return nil
    }
    let left = width / 2
    canvas.setBlendMode(.copy)
    canvas.draw(image, in: CGRect(x: left, y: outputHeight - height, width: width, height: height))
    let data = raw.assumingMemoryBound(to: UInt8.self)
    for row in 0 ..< height {
        let line = data + row * rowBytes
        for x in 0 ..< left {
            memcpy(line + x * pixelBytes, line + left * pixelBytes, pixelBytes)
        }
        for x in (left + width) ..< outputWidth {
            memcpy(line + x * pixelBytes, line + (left + width - 1) * pixelBytes, pixelBytes)
        }
    }
    for row in height ..< outputHeight {
        memcpy(data + row * rowBytes, data + (height - 1) * rowBytes, rowBytes)
    }
    guard expandedPhotoGaussianBlur(raw, width: outputWidth, height: outputHeight, rowBytes: rowBytes, sigma: Double(width) / 24), let blurred = canvas.makeImage() else {
        return nil
    }
    guard let result = CGContext(data: nil, width: outputWidth, height: outputHeight, bitsPerComponent: 8, bytesPerRow: outputWidth * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    result.setBlendMode(.copy)
    result.draw(blurred, in: CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))
    return result.makeImage()
}

private func expandedPhotoGaussianBlur(_ data: UnsafeMutableRawPointer, width: Int, height: Int, rowBytes: Int, sigma: Double) -> Bool {
    let radius = max(1, Int(ceil(sigma * 3)))
    var kernel = (-radius ... radius).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
    let total = kernel.reduce(0, +)
    kernel = kernel.map { $0 / total }
    guard let scratch = malloc(rowBytes * height) else {
        return false
    }
    defer {
        free(scratch)
    }
    var source = vImage_Buffer(data: data, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: rowBytes)
    var target = vImage_Buffer(data: scratch, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: rowBytes)
    let flags = vImage_Flags(kvImageEdgeExtend)
    let background: [Float] = [0, 0, 0, 0]
    guard vImageConvolve_ARGBFFFF(&source, &target, nil, 0, 0, kernel, 1, UInt32(kernel.count), background, flags) == kvImageNoError else {
        return false
    }
    return vImageConvolve_ARGBFFFF(&target, &source, nil, 0, 0, kernel, UInt32(kernel.count), 1, background, flags) == kvImageNoError
}

func expandedPhotoFade(sharp: Bool) -> CAGradientLayer {
    let mask = CAGradientLayer()
    mask.startPoint = CGPoint(x: 0.5, y: 0)
    mask.endPoint = CGPoint(x: 0.5, y: 1)
    mask.locations = sharp ? [0, 0.66, 0.94, 1] : [0, 0.71, 0.90, 1]
    let opacity: [CGFloat] = sharp ? [1, 1, 0, 0] : [1, 1, 0.7, 0]
    mask.colors = opacity.map { NSColor.white.withAlphaComponent($0).cgColor }
    return mask
}

private final class NameContainer : View {
    let nameView = TextView()
    var statusControl: PremiumStatusControl?
    var leftStatusControl: PremiumStatusControl?
    private let leftBadge = View(frame: .zero)
    private let rightBadge = View(frame: .zero)
    private weak var displayedItem: TableRowItem?
    private var badgePeer: Peer?
    private var badgeColor: NSColor?
    private var badgeStateText: String?
    private var hidesEmojiStatus = false
    var badgeScale: CGFloat = 1 {
        didSet {
            if badgeScale != oldValue { needsLayout = true }
        }
    }

    var badgeWidth: CGFloat {
        return ((leftStatusControl.map { $0.frame.width + 2 } ?? 0) + (statusControl.map { $0.frame.width + 5 } ?? 0)) * badgeScale
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(nameView)
        for badge in [leftBadge, rightBadge] {
            badge.isEventLess = true
            badge.layer?.masksToBounds = false
            badge.autoresizesSubviews = false
            addSubview(badge)
        }
        layer?.masksToBounds = false
    }
    
    func update<Context: AccountContextProtocol>(_ item: PeerInfoHeadItem<Context>, animated: Bool) {
        displayedItem = item
        let samePeer = item.peer.map { badgePeer?.isEqual($0) == true } ?? (badgePeer == nil)
        guard !samePeer || badgeColor != item.accentColor || badgeStateText != item.stateText || hidesEmojiStatus != item.hideEmojiStatus else { return }
        badgePeer = item.peer
        badgeColor = item.accentColor
        badgeStateText = item.stateText
        hidesEmojiStatus = item.hideEmojiStatus
        if let peer = item.peer {
            let control = PremiumStatusControl.control(peer, account: item.context.account, inlinePacksContext: item.context.inlinePacksContext, left: false, isSelected: false, isBig: true, color: item.accentColor, cached: self.statusControl, animated: animated, autoupdate: !item.hideEmojiStatus)
            if let control = control {
                self.statusControl = control
                if control.superview !== rightBadge { rightBadge.addSubview(control) }
            } else if let view = self.statusControl {
                performSubviewRemoval(view, animated: animated)
                self.statusControl = nil
            }
        } else if let view = self.statusControl {
            performSubviewRemoval(view, animated: animated)
            self.statusControl = nil
        }
        
        if let peer = item.peer {
            let control = PremiumStatusControl.control(peer, account: item.context.account, inlinePacksContext: item.context.inlinePacksContext, left: true, isSelected: false, isBig: true, color: item.accentColor, cached: self.leftStatusControl, animated: animated)
            if let control = control {
                self.leftStatusControl = control
                if control.superview !== leftBadge { leftBadge.addSubview(control) }
            } else if let view = self.leftStatusControl {
                performSubviewRemoval(view, animated: animated)
                self.leftStatusControl = nil
            }
        } else if let view = self.leftStatusControl {
            performSubviewRemoval(view, animated: animated)
            self.leftStatusControl = nil
        }
        
        
        if let stateText = item.stateText, let control = statusControl, let peerId = item.peer?.id {
            control.userInteractionEnabled = item.peer?.isScam == false && item.peer?.isFake == false
            control.scaleOnClick = true
            control.removeAllHandlers()
            
            
            control.set(handler: { [weak self] control in
                guard let item = self?.displayedItem as? PeerInfoHeadItem<Context> else { return }
                let context = item.context
                if let emojiStatus = item.peer?.emojiStatus {
                    switch emojiStatus.content {
                    case let .starGift(_, _, _, slug, _, _, _, _, _):
                        PeerInfoUIHooks.shared.executeNftLink(item.context.meUrlDisplayPrefix + "nft/\(slug)", slug, item.context)
                    default:
                        prem(with: PremiumBoardingController(context: context, source: .profile(peerId)), for: context.window)
                    }
                } else {
                    let attr = parseMarkdownIntoAttributedString(stateText, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: .white), bold: MarkdownAttributeSet(font: .bold(.text), textColor: .white), link: MarkdownAttributeSet(font: .normal(.text), textColor: nightAccentPalette.link), linkAttribute: { contents in
                        return (NSAttributedString.Key.link.rawValue, contents)
                    }))
                    if !context.premiumIsBlocked {
                        let interactions = TextViewInteractions(processURL: { content in
                            if let content = content as? String {
                                if content == "premium" {
                                    prem(with: PremiumBoardingController(context: context, source: .profile(peerId)), for: context.window)
                                }
                            }
                        })
                        tooltip(for: control, text: "", attributedText: attr, interactions: interactions)
                    }
                }
            }, for: .Click)
        } else {
            statusControl?.removeAllHandlers()
            statusControl?.scaleOnClick = false
            statusControl?.userInteractionEnabled = false
        }
             
        needsLayout = true
    }
    
    override func layout() {
        super.layout()
        func placeBadge(_ control: PremiumStatusControl, in host: View, x: CGFloat) {
            let size = control.frame.size
            let visibleSize = NSSize(width: size.width * badgeScale, height: size.height * badgeScale)
            host.frame = NSRect(x: x, y: floorToScreenPixels(backingScaleFactor, (bounds.height - visibleSize.height) / 2) - 1,
                                width: visibleSize.width, height: visibleSize.height)
            host.setBoundsSize(size)
            control.setFrameOrigin(.zero)
        }
        var offset: CGFloat = 0
        if let control = leftStatusControl {
            placeBadge(control, in: leftBadge, x: 0)
            offset = leftBadge.frame.maxX + 2 * badgeScale
        }
        nameView.centerY(x: offset)
        if let control = statusControl {
            placeBadge(control, in: rightBadge, x: nameView.frame.maxX + 5 * badgeScale)
        }
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class PeerInfoHeaderIdentityView: View {
    private let nameView = NameContainer(frame: .zero)
    private let statusContainer = View()
    private let statusView = TextView()
    private var outgoingSubtitle: TextView?
    private var ratingView: PeerRatingView?
    private var displayedRating: TelegramStarRating?
    private var ratingColor: NSColor?
    private var showStatusView: TextButton?
    private weak var displayedItem: TableRowItem?
    private var nameLayout: TextViewLayout?
    private var statusLayout: TextViewLayout?
    private var nameSize: NSSize = .zero
    private var statusSize: NSSize = .zero
    private var expandedPhoto = false
    private var inlineName: TextViewLayout?
    private var inlineStatus: TextViewLayout?
    private var inlineNameSize: NSSize = .zero
    private var inlineStatusColor: NSColor = .white
    private var titleStyle: TitleStyle?
    private var statusStyle: StatusStyle?
    var forwardScroll: ((NSEvent) -> Void)?

    private struct TitleStyle: Equatable {
        let fontSize: CGFloat
        let width: CGFloat
        let color: NSColor?
    }

    private struct StatusStyle: Equatable {
        let mediaSubtitle: ProfileMediaSubtitle?
        let color: NSColor?
    }

    private static let navigationTitleHeight: CGFloat = {
        let text = NSAttributedString.initialize(string: "A", color: .black, font: .medium(.title))
        let layout = TextViewLayout(text, maximumNumberOfLines: 1)
        layout.measure(width: 64)
        return layout.layoutSize.height
    }()

    var nameHeight: CGFloat { inlineNameSize.height }
    var statusHeight: CGFloat { statusContentSize(ratingFraction: 1).height }

    private func statusContentSize(ratingFraction: CGFloat, showsStatusAction: Bool = true) -> NSSize {
        let text = statusView.frame.size
        let action = showsStatusAction ? showStatusView?.frame.size ?? .zero : .zero
        let rating = ratingView?.smallSize ?? .zero
        let height = max(text.height, action.height)
        let ratingHeight = height + max(0, rating.height - height) * ratingFraction
        let width = text.width + (action.width > 0 ? action.width + 4 : 0) + ratingInset(fraction: ratingFraction)
        return NSSize(width: width, height: ratingHeight)
    }

    private func ratingInset(fraction: CGFloat) -> CGFloat {
        return ratingView.map { ($0.smallSize.width + 3) * fraction } ?? 0
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        layer?.masksToBounds = false
        autoresizesSubviews = false
        statusContainer.isEventLess = true
        statusContainer.layer?.masksToBounds = false
        statusContainer.addSubview(statusView)
        addSubview(nameView)
        addSubview(statusContainer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func scrollWheel(with event: NSEvent) {
        if let forwardScroll {
            forwardScroll(event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    func badgeFrame(in view: NSView) -> NSRect? {
        guard let control = nameView.statusControl else { return nil }
        return view.convert(control.bounds, from: control)
    }

    func matchesProfileSubtitle(_ subtitle: ProfileMediaSubtitle?) -> Bool {
        guard let subtitle else { return false }
        return subtitle.text.string == inlineStatus?.attributedString.string
    }

    func update<Context>(_ item: PeerInfoHeadItem<Context>, animated: Bool) {
        let itemChanged = displayedItem !== item
        if itemChanged {
            displayedItem = item
            nameView.update(item, animated: animated)
            statusView.isSelectable = item.threadId == nil
            statusView.scaleOnClick = item.threadId != nil
            statusView.removeAllHandlers()
            if item.isTopic {
                statusView.set(handler: { [weak item] _ in
                    item?.openNavigationTopics()
                }, for: .Click)
            }
            updateStatusControls(item, animated: animated)
        }
        inlineNameSize = item.nameSize
        inlineStatusColor = item.grayTextColor
        let expandedChanged = expandedPhoto != item.isAvatarExpanded
        expandedPhoto = item.isAvatarExpanded
        if expandedChanged || nameSize != item.nameLayout.layoutSize
            || nameLayout?.attributedString.isEqual(to: item.nameLayout.attributedString) != true {
            nameLayout = item.nameLayout
            nameSize = item.nameLayout.layoutSize
            inlineName = item.effectiveNameLayout
            let previousStyle = titleStyle
            titleStyle = nil
            if let previousStyle {
                applyTitleStyle(previousStyle)
            } else {
                nameView.nameView.update(inlineName)
                nameView.needsLayout = true
            }
        }
        if expandedChanged || statusSize != item.statusLayout.layoutSize
            || statusLayout?.attributedString.isEqual(to: item.statusLayout.attributedString) != true {
            statusLayout = item.statusLayout
            statusSize = item.statusLayout.layoutSize
            inlineStatus = item.effectiveStatusLayout
            if statusStyle?.mediaSubtitle == nil {
                let previousStyle = statusStyle
                statusStyle = nil
                if let previousStyle {
                    applyStatusStyle(previousStyle)
                } else {
                    statusView.update(inlineStatus)
                }
            }
        }
    }

    private func applyTitleStyle(_ style: TitleStyle?) {
        guard titleStyle != style else { return }
        titleStyle = style
        if let style, let inlineName {
            let text = NSMutableAttributedString(attributedString: inlineName.attributedString)
            let range = NSRange(location: 0, length: text.length)
            text.addAttribute(.font, value: NSFont.medium(style.fontSize), range: range)
            if let color = style.color {
                text.addAttribute(.foregroundColor, value: color, range: range)
            }
            let layout = TextViewLayout(text, maximumNumberOfLines: 1, alignment: .center)
            layout.interactions = inlineName.interactions
            layout.measure(width: style.width)
            nameView.nameView.update(layout)
        } else {
            nameView.nameView.update(inlineName)
        }
        nameView.needsLayout = true
    }

    private func applyStatusStyle(_ style: StatusStyle) {
        guard statusStyle != style else { return }
        statusStyle = style
        if let mediaSubtitle = style.mediaSubtitle {
            let text = NSMutableAttributedString(attributedString: mediaSubtitle.text)
            if let color = style.color {
                text.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: text.length))
            }
            let layout = TextViewLayout(text, maximumNumberOfLines: 1, alwaysStaticItems: true)
            layout.measure(width: .greatestFiniteMagnitude)
            statusView.update(layout)
        } else if let color = style.color, let inlineStatus {
            statusView.update(overlayTextLayout(inlineStatus, color: color, alwaysStaticItems: true))
        } else {
            statusView.update(inlineStatus)
        }
    }

    func cancelSubtitleSlide() {
        let outgoing = outgoingSubtitle
        outgoingSubtitle = nil
        outgoing?.removeFromSuperview()
        statusView.layer?.removeAnimation(forKey: "profileSubtitleSlide")
        statusView.layer?.removeAnimation(forKey: "profileSubtitleOpacity")
    }

    private func animateSubtitleChange(from layout: TextViewLayout, direction: CGFloat) {
        cancelSubtitleSlide()
        let outgoing = TextView()
        outgoing.isEventLess = true
        outgoing.update(layout)
        statusContainer.addSubview(outgoing)
        outgoingSubtitle = outgoing

        let curve = CAMediaTimingFunction(controlPoints: 0.380, 0.700, 0.125, 1)
        func slide(_ view: TextView, from: CGFloat, to: CGFloat) {
            guard let layer = view.layer else { return }
            let animation = layer.makeAnimation(from: NSNumber(value: Double(from)), to: NSNumber(value: Double(to)),
                                                keyPath: "transform.translation.x", timingFunction: .easeOut,
                                                duration: 0.4, mediaTimingFunction: curve, additive: true)
            layer.add(animation, forKey: "profileSubtitleSlide")
        }
        slide(outgoing, from: 0, to: -direction * 100)
        slide(statusView, from: direction * 100, to: 0)
        outgoing.layer?.animateAlpha(from: 1, to: 0, duration: 0.3, timingFunction: .easeInEaseOut, removeOnCompletion: false) { [weak self, weak outgoing] _ in
            guard let self, let outgoing, self.outgoingSubtitle === outgoing else { return }
            self.outgoingSubtitle = nil
            outgoing.removeFromSuperview()
        }
        if let layer = statusView.layer {
            let animation = layer.makeAnimation(from: NSNumber(value: 0), to: NSNumber(value: 1), keyPath: "opacity",
                                                timingFunction: .easeInEaseOut, duration: 0.3)
            layer.add(animation, forKey: "profileSubtitleOpacity")
        }
    }

    @discardableResult
    func place(centerX: CGFloat, nameCenterY: CGFloat, statusCenterY: CGFloat, navigation: NSRect? = nil,
               availableWidth: CGFloat = .greatestFiniteMagnitude, colored: Bool = false,
               mediaSubtitle: ProfileMediaSubtitle? = nil, subtitleOpacity: CGFloat = 1, subtitleOffsetY: CGFloat = 0,
               animateSubtitleSlide: Bool = false, transition: ContainedViewLayoutTransition) -> Bool {
        let titleTop = nameCenterY - inlineNameSize.height / 2
        let statusTextHeight = inlineStatus?.attributedString.length == 0 ? 0 : (inlineStatus?.layoutSize.height ?? 0)
        let placement = PeerInfoHeaderStack.titlePlacement(inlineTop: titleTop, navigation: navigation,
                                                           titleHeight: Self.navigationTitleHeight, statusHeight: statusTextHeight,
                                                           backingScale: backingScaleFactor)
        let progress = placement.progress
        let fontSize = FontSize.huge + (FontSize.title - FontSize.huge) * progress
        nameView.badgeScale = fontSize / FontSize.huge
        let widthLimit = max(1, min(ceil(inlineNameSize.width), floor(availableWidth - nameView.badgeWidth)))
        applyTitleStyle(progress > 0 ? TitleStyle(fontSize: fontSize, width: widthLimit,
                                                  color: placement.pinned ? (colored ? .white : theme.colors.text) : nil) : nil)
        let statusColor = placement.pinned ? (colored ? inlineStatusColor : theme.colors.grayText) : nil
        let previousSubtitle = statusStyle?.mediaSubtitle
        let previousLayout = statusView.textLayout
        if previousSubtitle != nil && (!animateSubtitleSlide || mediaSubtitle == nil) {
            cancelSubtitleSlide()
        }
        applyStatusStyle(StatusStyle(mediaSubtitle: mediaSubtitle, color: statusColor))
        if animateSubtitleSlide, let mediaSubtitle, let previousSubtitle, let previousLayout,
           let previous = previousSubtitle.tabIndex, let current = mediaSubtitle.tabIndex,
           previousSubtitle.tabId != mediaSubtitle.tabId, previous != current,
           previousSubtitle.text.string != mediaSubtitle.text.string {
            animateSubtitleChange(from: previousLayout, direction: current > previous ? 1 : -1)
        }
        if statusView.alphaValue != subtitleOpacity { statusView.alphaValue = subtitleOpacity }

        let name = progress > 0 ? NSSize(width: nameView.nameView.frame.width + nameView.badgeWidth,
                                        height: max(nameView.nameView.frame.height, inlineNameSize.height * (1 - progress) + Self.navigationTitleHeight * progress)) : inlineNameSize
        let ratingFraction = 1 - progress
        let statusOffset = ratingInset(fraction: ratingFraction)
        let showsStatusAction = mediaSubtitle == nil
        let status = statusContentSize(ratingFraction: ratingFraction, showsStatusAction: showsStatusAction)
        let inlineStatusY = statusCenterY - status.height / 2
        let centeredStatusInset = round((status.height - statusView.frame.height) / 2)
        let compactStatusY = placement.top + Self.navigationTitleHeight + PeerInfoHeaderStack.navigationTitleSpacing - centeredStatusInset
        let statusY = inlineStatusY + (compactStatusY - inlineStatusY) * progress
        let top = min(placement.top, statusY)
        let height = max(placement.top + name.height, statusY + status.height) - top
        let width = max(name.width, status.width)
        func place(_ view: NSView, _ frame: NSRect) {
            if frame != view.frame {
                transition.updateFrame(view: view, frame: frame)
            }
        }
        let left = floorToScreenPixels(backingScaleFactor, centerX - width / 2)
        func centeredX(_ childWidth: CGFloat) -> CGFloat {
            return floorToScreenPixels(backingScaleFactor, centerX - childWidth / 2) - left
        }
        place(self, NSRect(x: left, y: top, width: width, height: height))
        place(nameView, NSRect(x: centeredX(name.width), y: placement.top - top, width: name.width, height: name.height))
        place(statusContainer, NSRect(x: centeredX(status.width), y: statusY - top, width: status.width, height: status.height))
        place(statusView, statusView.centerFrameY(x: statusOffset).offsetBy(dx: 0, dy: subtitleOffsetY))
        if let outgoingSubtitle {
            let origin = centeredX(outgoingSubtitle.frame.width) - statusContainer.frame.minX
            place(outgoingSubtitle, outgoingSubtitle.centerFrameY(x: origin))
        }
        if let rating = ratingView {
            let hidden = ratingFraction == 0
            let interactive = ratingFraction == 1
            if rating.alphaValue != ratingFraction { rating.alphaValue = ratingFraction }
            if rating.isHidden != hidden { rating.isHidden = hidden }
            if rating.userInteractionEnabled != interactive { rating.userInteractionEnabled = interactive }
            place(rating, rating.centerFrameY(x: statusOffset - rating.smallSize.width - 3))
        }
        if let button = showStatusView {
            if button.isHidden == showsStatusAction { button.isHidden = !showsStatusAction }
            let interactive = showsStatusAction && subtitleOpacity == 1
            if button.userInteractionEnabled != interactive { button.userInteractionEnabled = interactive }
            if showsStatusAction {
                if button.alphaValue != subtitleOpacity { button.alphaValue = subtitleOpacity }
                place(button, button.centerFrameY(x: statusView.frame.maxX + 4))
            }
        }
        return placement.pinned
    }

    private func updateStatusControls<Context>(_ item: PeerInfoHeadItem<Context>, animated: Bool) {
        if let rating = item.rating, !item.editing {
            let current: PeerRatingView
            if let view = self.ratingView {
                current = view
            } else {
                current = PeerRatingView(frame: .zero)
                self.ratingView = current
                statusContainer.addSubview(current)
            }
            let textColor = item.colorfulProfile ? item.backgroundGradient[0] : NSColor(0x000000)
            if displayedRating != rating || ratingColor != textColor {
                displayedRating = rating
                ratingColor = textColor
                current.set(data: rating, context: item.context, borderColor: NSColor(0xffffff), bgColor: NSColor(0xffffff), textColor: textColor, animated: animated)
                current.change(size: current.smallSize, animated: animated)
                current.updateLayout(size: current.smallSize, transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
                current.setSingle(handler: { [weak self] _ in
                    (self?.displayedItem as? PeerInfoHeadItem<Context>)?.previewRatig()
                }, for: .Click)
            }

        } else if let view = self.ratingView {
            performSubviewRemoval(view, animated: animated)
            self.ratingView = nil
            displayedRating = nil
            ratingColor = nil
        }
        if item.statusIsHidden {
            let current: TextButton
            if let view = self.showStatusView {
                current = view
            } else {
                current = TextButton()
                current.set(font: .medium(.small), for: .Normal)
                current.scaleOnClick = true
                statusContainer.addSubview(current)
                self.showStatusView = current
            }
            current.set(color: item.accentColor, for: .Normal)
            current.set(background: item.accentColor.withAlphaComponent(0.2), for: .Normal)
            current.set(text: strings().peerStatusShow, for: .Normal)
            current.sizeToFit(NSMakeSize(5, 5))
            current.layer?.cornerRadius = current.frame.height * 0.5
            current.removeAllHandlers()
            current.set(handler: { [weak item] _ in
                item?.showStatusUnlocker()
            }, for: .Click)
        } else if let view = showStatusView {
            performSubviewRemoval(view, animated: animated)
            self.showStatusView = nil
        }
    }
}

final class ProfileGiftBubbleLayer: SimpleLayer {
    static let diameter: CGFloat = 60

    static func deformation(_ moment: ProfileOrbitMoment, time: Double, reduceMotion: Bool) -> CGAffineTransform {
        let pull = hypot(moment.pull.width, moment.pull.height)
        let angle = pull > 0.01 ? atan2(moment.pull.height, moment.pull.width) : 0
        let stretch = 0.28 * tanh(pull / max(moment.radius * 0.55, 1))
        let wobble = reduceMotion ? 0 : 0.015 * sin(time * 2)
        return CGAffineTransform(rotationAngle: angle)
            .scaledBy(x: 1 + stretch - moment.squash.width * 0.15 + wobble, y: 1 - stretch * 0.40 - moment.squash.height * 0.15 - wobble)
            .rotated(by: -angle)
    }

    init(tint: NSColor) {
        super.init()
        let size = Self.diameter
        bounds = CGRect(x: 0, y: 0, width: size, height: size)
        cornerRadius = size / 2
        masksToBounds = true

        let fill = SimpleGradientLayer()
        fill.frame = bounds
        fill.type = .radial
        fill.startPoint = CGPoint(x: 0.46, y: 0.43)
        fill.endPoint = CGPoint(x: 0.98, y: 0.94)
        fill.colors = [.clear, tint.withAlphaComponent(0.13), tint.withAlphaComponent(0.52), tint.withAlphaComponent(0.38)].map(\.cgColor)
        fill.locations = [0, 0.57, 0.82, 1]
        addSublayer(fill)

        let rim = SimpleGradientLayer()
        rim.frame = bounds
        rim.startPoint = CGPoint(x: 0.2, y: 0.1)
        rim.endPoint = CGPoint(x: 0.8, y: 0.9)
        rim.colors = [NSColor.white.withAlphaComponent(0.57), tint.withAlphaComponent(0.36), NSColor.white.withAlphaComponent(0.22)].map(\.cgColor)
        let outline = SimpleShapeLayer()
        outline.frame = bounds
        outline.path = CGPath(ellipseIn: bounds.insetBy(dx: 0.8, dy: 0.8), transform: nil)
        outline.fillColor = NSColor.clear.cgColor
        outline.strokeColor = NSColor.white.cgColor
        outline.lineWidth = 1.6
        rim.mask = outline
        addSublayer(rim)

        let specular = SimpleGradientLayer()
        specular.frame = CGRect(x: 8, y: 7, width: 22, height: 15)
        specular.type = .radial
        specular.startPoint = CGPoint(x: 0.5, y: 0.5)
        specular.endPoint = CGPoint(x: 1, y: 1)
        specular.colors = [NSColor.white.withAlphaComponent(0.52).cgColor, NSColor.clear.cgColor]
        specular.setAffineTransform(CGAffineTransform(rotationAngle: -.pi / 6))
        addSublayer(specular)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class GiftIconLayer: SimpleLayer {
    private static let glint = generateImage(CGSize(width: 12, height: 12), contextGenerator: { size, context in
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: center.x, y: 0))
        for point in [
            CGPoint(x: center.x + 1, y: center.y - 1), CGPoint(x: size.width, y: center.y),
            CGPoint(x: center.x + 1, y: center.y + 1), CGPoint(x: center.x, y: size.height),
            CGPoint(x: center.x - 1, y: center.y + 1), CGPoint(x: 0, y: center.y),
            CGPoint(x: center.x - 1, y: center.y - 1),
        ] {
            path.addLine(to: point)
        }
        path.closeSubpath()
        context.setFillColor(NSColor.white.cgColor)
        context.addPath(path)
        context.fillPath()
    })

    var gift: ProfileGiftsContext.State.StarGift
    private let bubble: ProfileGiftBubbleLayer?
    private let glass: ProfileGiftGlass?
    private let sticker: InlineStickerItemLayer
    private var patternLayer: InlineStickerItemLayer?
    var symbolDidLoad: (() -> Void)?
    private let globe: ProfileGiftSparkles
    private let rearGlints: [SimpleLayer]
    private let frontGlints: [SimpleLayer]
    let lightColor: SIMD3<Float>
    var orbitPosition: CGPoint = .zero

    init?(context: any AccountContextProtocol, gift: ProfileGiftsContext.State.StarGift) {
        guard let unique = gift.gift.unique else { return nil }
        var model: TelegramMediaFile?
        var pattern: TelegramMediaFile?
        var tint = NSColor.white
        for attribute in unique.attributes {
            if case let .model(_, file, _, _) = attribute {
                model = file
            } else if case let .pattern(_, file, _) = attribute {
                pattern = file
            } else if case let .backdrop(_, _, innerColor, _, _, _, _) = attribute {
                tint = theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: innerColor)))
            }
        }
        guard let model else { return nil }
        let glass = ProfileGiftGlass(tint: tint)
        self.gift = gift
        let light = tint.usingColorSpace(.sRGB) ?? .white
        self.lightColor = SIMD3(Float(light.redComponent), Float(light.greenComponent), Float(light.blueComponent))
        self.glass = glass
        self.bubble = glass == nil ? ProfileGiftBubbleLayer(tint: tint) : nil
        let stickerSize: CGFloat = glass == nil ? 32 : 64
        self.sticker = InlineStickerItemLayer(account: context.account, file: model, size: CGSize(width: stickerSize, height: stickerSize), playPolicy: .playCount(1))
        self.globe = ProfileGiftSparkles(count: glass == nil ? 12 : 16, seed: UInt64(bitPattern: unique.id))
        self.rearGlints = glass == nil ? (0 ..< 12).map { _ in SimpleLayer() } : []
        self.frontGlints = glass == nil ? (0 ..< 12).map { _ in SimpleLayer() } : []
        super.init()

        let side = ProfileGiftBubbleLayer.diameter
        bounds = CGRect(x: 0, y: 0, width: side, height: side)
        if let glass {
            sticker.contentsGravity = .resizeAspect
            glass.attach(to: self, sticker: sticker)
            if let pattern {
                patternLayer = InlineStickerItemLayer(account: context.account, file: pattern, size: CGSize(width: 64, height: 64), playPolicy: .framesCount(1), contentDidUpdate: { [weak self, weak glass] image in
                    if glass?.setSymbol(image) == true {
                        self?.symbolDidLoad?()
                    }
                })
            }
            return
        }
        if let bubble {
            bubble.position = CGPoint(x: bounds.midX, y: bounds.midY)
            addSublayer(bubble)
        }
        for glint in rearGlints {
            glint.contents = Self.glint
            addSublayer(glint)
        }
        sticker.frame = CGSize(width: 32, height: 32).centered(in: bounds)
        addSublayer(sticker)
        for glint in frontGlints {
            glint.contents = Self.glint
            addSublayer(glint)
        }
    }

    override init(layer: Any) {
        let original = layer as! GiftIconLayer
        self.gift = original.gift
        self.lightColor = original.lightColor
        self.bubble = original.bubble
        self.glass = original.glass
        self.sticker = original.sticker
        self.globe = original.globe
        self.rearGlints = original.rearGlints
        self.frontGlints = original.frontGlints
        super.init(layer: layer)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func attach(to view: View) {
        sticker.superview = view
        view.layer?.addSublayer(self)
    }

    func hideDrop() {
        opacity = 0
        if sticker.isPlayable == true { sticker.isPlayable = false }
        glass?.release()
    }

    private func updateStickerPlayback(held: Bool, reduceMotion: Bool) {
        if held && !reduceMotion {
            if sticker.isPlayable != true {
                sticker.stopped = false
                sticker.isPlayable = true
            } else if sticker.stopped {
                sticker.playAgain()
            }
        } else if sticker.isPlayable == true && (reduceMotion || sticker.playerState != .playing) {
            sticker.isPlayable = false
        }
    }

    func topClearance(_ moment: ProfileOrbitMoment, radius: CGFloat, time: Double, reduceMotion: Bool) -> CGFloat {
        if glass != nil {
            return ProfileGiftGlass.topClearance(radius: radius, moment: moment)
        }
        let transform = ProfileGiftBubbleLayer.deformation(moment, time: time, reduceMotion: reduceMotion)
        return radius * hypot(transform.b, transform.d) + 2
    }

    func update(_ moment: ProfileOrbitMoment, radius: CGFloat, scale: CGFloat, opacity: CGFloat, dt: Double, now: Double, reduceMotion: Bool, showsLens: Bool, host: NSView) {
        let dim = glass == nil ? 0.08 * min(max(-moment.z / 100, 0), 1) : 0
        self.opacity = Float(opacity * (1 - dim))
        updateStickerPlayback(held: moment.isPlaying, reduceMotion: reduceMotion)

        if let glass {
            bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            let time = reduceMotion ? 0 : now
            let grow = min(max(moment.grow, 0), 1)
            if !reduceMotion {
                globe.step(dt: dt, center: position, radius: radius, grow: grow)
            }
            let stars = globe.packed(radius: radius, time: time, grow: grow, beat: moment.beat)
            let pull = ProfileGiftGlass.liquidPull(moment.pull, radius: radius, orbitRadius: moment.radius)
            let size = radius * 0.95 * (1 + 0.2 * grow)
            let driftX: CGFloat = reduceMotion ? 0 : radius * 0.07 * sin(time * 0.43)
            let driftY: CGFloat = reduceMotion ? 0 : radius * (0.06 * sin(time * 0.61 + 1) + 0.03 * sin(time * 1.1))
            sticker.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            sticker.position = CGPoint(x: radius + pull.width * 0.45 + driftX, y: radius + pull.height * 0.45 + driftY)
            sticker.setAffineTransform(CGAffineTransform(rotationAngle: 5 * .pi / 180 * sin(time * 0.5)))
            let rasterOffset = ProfileGiftGlass.rasterOffset(at: position, in: host, scale: scale)
            glass.update(radius: radius, scale: scale, time: time, moment: moment, stars: stars,
                         showsLens: showsLens, rasterOffset: rasterOffset)
            return
        }

        let visualScale = radius / (ProfileGiftBubbleLayer.diameter / 2)
        setAffineTransform(CGAffineTransform(scaleX: visualScale, y: visualScale))
        let radius = ProfileGiftBubbleLayer.diameter / 2
        bubble?.setAffineTransform(ProfileGiftBubbleLayer.deformation(moment, time: now, reduceMotion: reduceMotion))
        let lean = reduceMotion ? 0 : -0.22 * tanh(moment.pull.width / max(moment.radius, 1))
        sticker.setAffineTransform(CGAffineTransform(rotationAngle: lean))

        if !reduceMotion {
            globe.step(dt: dt, center: position, radius: moment.radius, grow: moment.grow)
        }
        let points = globe.packed(radius: radius, time: reduceMotion ? 0 : now, grow: moment.grow, beat: moment.beat)
        var rearCount = 0
        var frontCount = 0
        for index in stride(from: 0, to: points.count, by: 8) {
            let front = points[index + 7] > 0
            let glint: SimpleLayer
            if front {
                glint = frontGlints[frontCount]
                frontCount += 1
            } else {
                glint = rearGlints[rearCount]
                rearCount += 1
            }
            let size = CGFloat(points[index + 2]) * 1.45
            glint.isHidden = false
            let offset = CGPoint(x: CGFloat(points[index]), y: CGFloat(points[index + 1]))
            let limit = min(1, (radius - size / 2) / max(hypot(offset.x, offset.y), 1))
            glint.position = CGPoint(x: radius + offset.x * limit, y: radius + offset.y * limit)
            glint.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            glint.opacity = points[index + 5] * (front ? 0.67 : 0.48)
            glint.setAffineTransform(CGAffineTransform(rotationAngle: atan2(CGFloat(points[index + 4]), CGFloat(points[index + 3]))))
        }
        for glint in rearGlints.dropFirst(rearCount) { glint.isHidden = true }
        for glint in frontGlints.dropFirst(frontCount) { glint.isHidden = true }
    }
}

private let giftStatusCoverIntroDelay: Double = 0.2
private let giftStatusTooltipDelay: Double = 0.5

final class SpawnGiftsView: View {
    private final class GiftMorphSource: View, MorphCornerProviding, MorphHoldObserving, MorphLiveLandingSource {
        weak var owner: SpawnGiftsView?
        weak var gift: GiftIconLayer?
        private var giftId = ""

        var morphCornerRadius: CGFloat { min(bounds.width, bounds.height) / 2 }
        var morphLandingLayer: CALayer? { gift }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func resolve(gift: GiftIconLayer, id: String) -> NSView? {
            guard let owner, owner.canInteract, owner.layers[id] === gift, gift.opacity > 0.3,
                  owner.heldGift == nil || owner.heldGift === gift,
                  owner.orbit.satellites.contains(where: { $0.id == id && !$0.leaving }) else { return nil }
            let host = owner.displayHost(for: gift.zPosition)
            guard gift.superlayer === host.layer else { return nil }
            self.gift = gift
            giftId = id
            frame = gift.frame
            if superview !== host {
                host.addSubview(self)
            }
            return self
        }

        func morphHoldDidChange(_ isHeld: Bool) {
            if let owner {
                gift?.isHidden = isHeld || !owner.orbit.satellites.contains(where: { $0.id == giftId && !$0.leaving })
                owner.heldGift = isHeld ? gift : nil
                owner.orbit.cruise = isHeld || owner.orbit.reduceMotion ? 0 : 0.35
                owner.refresh()
            } else {
                gift?.isHidden = isHeld
            }
            if !isHeld {
                removeFromSuperview()
            }
        }
    }

    private final class Foreground: View {
        weak var owner: SpawnGiftsView?

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            layer?.isOpaque = false
            layer?.masksToBounds = true
            if #available(macOS 10.15, *) {
                layer?.cornerCurve = .continuous
            }
        }

        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !isHiddenOrHasHiddenAncestor, let owner, owner.canInteract,
                  bounds.contains(convert(point, from: superview)),
                  owner.grabPoint(at: owner.convert(point, from: superview), in: self) != nil else { return nil }
            return self
        }

        override func mouseDown(with event: NSEvent) { owner?.mouseDown(with: event) }
        override func mouseDragged(with event: NSEvent) { owner?.mouseDragged(with: event) }
        override func mouseUp(with event: NSEvent) { owner?.mouseUp(with: event) }

        override func scrollWheel(with event: NSEvent) {
            owner?.viewportTable?.scrollWheel(with: event)
        }
    }

    private let foreground = Foreground(frame: .zero)
    private let giftMorphSource = GiftMorphSource(frame: .zero)
    private weak var viewportTable: TableView?

    private let orbit = ProfileOrbit(ids: [], keepsHeldGiftCentered: true)
    private let avatarRim: ProfileGiftDropLayer? = ProfileGiftDropLayer.isAvailable ? ProfileGiftDropLayer(pass: .rim) : nil
    private weak var avatar: Control?
    var musicLighting: ((CGFloat, CGRect, ProfileOrbitPulse, [Float]) -> Void)?
    var hasColoredProfile = false
    private var giftsDisposable: Disposable?
    private var giftsContext: ProfileGiftsContext?
    private var context: (any AccountContextProtocol)?
    private var peer: EnginePeer?
    private var layers: [String: GiftIconLayer] = [:]
    private weak var heldGift: GiftIconLayer?
    private var displayLink: SharedDisplayLinkDriver.Link?
    private var transitionFraction: CGFloat = 1
    private var scheduledAnimateIn = false
    private var pointer: ProfileGiftDrag?
    private let music = ProfileGiftMusic()
    private let musicSubscription = MetaDisposable()
    private var musicPeerId: PeerId?

    var avatarFrame: CGRect = .zero

    private var orbitScale: CGFloat {
        min(1, max(0.25, (bounds.width - 16) / 408))
    }

    var motionBounds: CGRect {
        guard foreground.superview != nil else { return .zero }
        return convert(foreground.bounds, from: foreground)
    }

    func updateViewport(in table: TableView?) {
        guard let table, let container = table.superview, isDescendant(of: table) else {
            if viewportTable != nil || foreground.superview != nil {
                viewportTable = nil
                foreground.removeFromSuperview()
                refresh()
            }
            return
        }
        viewportTable = table
        if foreground.superview !== container {
            foreground.removeFromSuperview()
            container.addSubview(foreground, positioned: .above, relativeTo: table)
        }
        syncViewport(with: table)
    }

    private func syncViewport(with table: TableView) {
        if foreground.frame != table.frame {
            foreground.frame = table.frame
        }
        let cornerRadius = table.layer?.cornerRadius ?? 0
        if foreground.layer?.cornerRadius != cornerRadius {
            foreground.layer?.cornerRadius = cornerRadius
        }
    }

    func displayPosition(_ position: CGPoint, in host: View, viewport: CGRect, clearance: CGFloat) -> CGPoint {
        let viewportTop = host === self ? max(viewport.minY, bounds.minY) : viewport.minY
        let minimumY = viewportTop + min(clearance, viewport.height / 2)
        let rolloff: CGFloat = 8
        let overlap = max(0, rolloff - abs(position.y - minimumY))
        return CGPoint(x: position.x, y: max(position.y, minimumY) + overlap * overlap / (4 * rolloff))
    }

    func displayHost(for depth: CGFloat) -> View {
        return depth < 0 ? self : foreground
    }

    private var showsGiftBubbles: Bool {
        window != nil && !isHiddenOrHasHiddenAncestor && transitionFraction < 1 &&
            !scheduledAnimateIn && !avatarFrame.isEmpty && !motionBounds.isEmpty
    }

    private var canInteract: Bool {
        showsGiftBubbles && transitionFraction < 0.05 && layers.values.contains { $0.opacity > 0.3 }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        foreground.owner = self
        giftMorphSource.owner = self
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateMotionPreference), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        let center = NotificationCenter.default
        for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            center.addObserver(self, selector: #selector(refreshMusicVisibility), name: name, object: nil)
        }
        updateMotionPreference()
    }

    @objc private func refreshMusicVisibility() {
        refresh()
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    override func viewDidHide() {
        super.viewDidHide()
        refresh()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        refresh()
    }

    @objc private func updateMotionPreference() {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        orbit.reduceMotion = reduced
        orbit.cruise = reduced || heldGift != nil ? 0 : 0.35
        refresh()
    }

    func attachAvatarRim(to avatar: Control) {
        self.avatar = avatar
        guard let avatarRim else { return }
        avatarRim.zPosition = 1
        avatarRim.isHidden = true
        avatar.layer?.addSublayer(avatarRim)
    }

    private func orbitPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - avatarFrame.midX) / orbitScale, y: (point.y - avatarFrame.midY) / orbitScale)
    }

    private func grabPoint(at local: CGPoint, in host: View) -> CGPoint? {
        let targetPoint = host.convert(local, from: self)
        let overAvatar = hypot(local.x - avatarFrame.midX, local.y - avatarFrame.midY) < avatarFrame.width / 2
        let hit = layers.compactMap { id, layer -> (String, GiftIconLayer, CALayer)? in
            let displayed = layer.presentation() ?? layer
            guard layer.superlayer === host.layer, !displayed.isHidden, displayed.opacity > 0.3,
                  !overAvatar || displayed.zPosition > 0 else { return nil }
            let distance = hypot(targetPoint.x - displayed.position.x, targetPoint.y - displayed.position.y)
            return distance < displayed.frame.width * 0.55 ? (id, layer, displayed) : nil
        }.max { $0.2.zPosition < $1.2.zPosition }
        guard let (id, layer, displayed) = hit else { return nil }
        let target = CGPoint(x: layer.orbitPosition.x + (targetPoint.x - displayed.position.x) / orbitScale,
                             y: layer.orbitPosition.y + (targetPoint.y - displayed.position.y) / orbitScale)
        if orbit.hitTest(target) == id { return target }
        return orbit.hitTest(layer.orbitPosition) == id ? layer.orbitPosition : nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        let local = convert(point, from: superview)
        if canInteract, motionBounds.contains(local) {
            if grabPoint(at: local, in: self) != nil { return self }
            let spinArea = CGRect(x: avatarFrame.midX - 204 * orbitScale, y: bounds.minY, width: 408 * orbitScale, height: avatarFrame.maxY)
            if hit === self, spinArea.contains(local) { return self }
        }
        return hit === self ? nil : hit
    }

    override func mouseDown(with event: NSEvent) {
        guard canInteract, !event.modifierFlags.contains(.control) else { return }
        let local = convert(event.locationInWindow, from: nil)
        let point = orbitPoint(local)
        pointer = ProfileGiftDrag(at: point, time: event.timestamp)
        let target = grabPoint(at: local, in: foreground) ?? grabPoint(at: local, in: self)
            ?? CGPoint(x: orbit.bounds.maxX + 200, y: orbit.bounds.minY)
        _ = orbit.drag(translation: .zero, from: target, now: CACurrentMediaTime())
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        guard canInteract, var pointer else { return }
        let point = orbitPoint(convert(event.locationInWindow, from: nil))
        let translation = CGSize(width: point.x - pointer.start.x, height: point.y - pointer.start.y)
        _ = pointer.record(point, at: event.timestamp)
        pointer.dragged = pointer.dragged || hypot(translation.width, translation.height) >= 8
        self.pointer = pointer
        _ = orbit.drag(translation: translation, from: pointer.start, now: CACurrentMediaTime())
        refresh()
    }

    override func mouseUp(with event: NSEvent) {
        guard var pointer else { return }
        self.pointer = nil
        let local = convert(event.locationInWindow, from: nil)
        let point = orbitPoint(local)
        let translation = CGSize(width: point.x - pointer.start.x, height: point.y - pointer.start.y)
        let velocity = pointer.record(point, at: event.timestamp)
        let outcome = orbit.release(translation: translation, velocity: velocity, now: CACurrentMediaTime(), wasDragged: pointer.dragged)
        refresh()
        if !pointer.dragged, motionBounds.contains(local), case let .tapped(id)? = outcome, let layer = layers[id] {
            openGift(layer)
        }
    }

    func update(context: any AccountContextProtocol, giftsContext: ProfileGiftsContext, peer: EnginePeer, avatarTransitionFraction: CGFloat) {
        transitionFraction = avatarTransitionFraction
        if self.context !== context {
            stopMusic()
        }
        self.context = context
        if self.giftsContext !== giftsContext || self.peer?.id != peer.id {
            giftsDisposable?.dispose()
            orbit.cancelTouch()
            pointer = nil
            self.giftsContext = giftsContext
            self.peer = peer
            let peerId = peer.id
            giftsDisposable = combineLatest(
                queue: Queue.mainQueue(),
                giftsContext.state,
                context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                |> map { peer -> Int64? in
                    if case let .starGift(id, _, _, _, _, _, _, _, _) = peer?._asPeer().emojiStatus?.content {
                        return id
                    }
                    return nil
                }
                |> distinctUntilChanged
            ).start(next: { [weak self] state, giftStatusId in
                self?.updateGifts(state.gifts, excluding: giftStatusId)
            })
        }
        refresh()
    }

    func resetGifts() {
        guard giftsContext != nil else { return }
        transitionFraction = 1
        giftsDisposable?.dispose()
        giftsDisposable = nil
        giftsContext = nil
        context = nil
        peer = nil
        orbit.cancelTouch()
        orbit.setIds([])
        for layer in layers.values { layer.removeFromSuperlayer() }
        layers.removeAll()
        refresh()
    }

    private func updateGifts(_ gifts: [ProfileGiftsContext.State.StarGift], excluding statusId: Int64?) {
        guard let context else { return }
        var ids: [String] = []
        var seen = Set<String>()
        for gift in gifts where gift.pinnedToTop {
            guard let unique = gift.gift.unique, unique.id != statusId, seen.insert(unique.slug).inserted else { continue }
            let id = unique.slug
            if let existing = layers[id] {
                existing.gift = gift
                if existing !== heldGift {
                    existing.isHidden = false
                }
            } else {
                guard let layer = GiftIconLayer(context: context, gift: gift) else { continue }
                layer.opacity = 0
                layer.symbolDidLoad = { [weak self] in self?.refresh() }
                layer.attach(to: self)
                layers[id] = layer
            }
            ids.append(id)
            if ids.count == 12 { break }
        }
        orbit.setIds(ids)
        if !orbit.hasTouch { pointer = nil }
        if !showsGiftBubbles {
            for id in Set(layers.keys).subtracting(seen) {
                layers.removeValue(forKey: id)?.removeFromSuperlayer()
            }
        }
        refresh()
    }

    private func stopMusic() {
        guard musicPeerId != nil else { return }
        musicPeerId = nil
        musicSubscription.set(nil)
        music.reset()
    }

    private func updateMusicSubscription() {
        guard showsGiftBubbles, !layers.isEmpty, !orbit.reduceMotion, !NSApp.isHidden,
              window?.isMiniaturized == false, let context, let peer else {
            stopMusic()
            return
        }
        guard musicPeerId != peer.id else { return }
        stopMusic()
        musicPeerId = peer.id
        let subscription = MetaDisposable()
        musicSubscription.set(subscription)
        subscription.set((PeerInfoUIHooks.shared.profileMusicPlayback(context, peer.id)
        |> distinctUntilChanged(isEqual: { $0 === $1 })
        |> deliverOnMainQueue).start(next: { [weak self] player in
            self?.music.setPlayer(player)
        }))
    }

    private func refresh() {
        updateMusicSubscription()
        if !showsGiftBubbles || transitionFraction >= 0.05 {
            if orbit.hasTouch { orbit.cancelTouch() }
            pointer = nil
        }
        render(dt: 0)
        if showsGiftBubbles && (heldGift != nil || orbit.isMoving) {
            if displayLink == nil {
                displayLink = SharedDisplayLinkDriver.shared.add { [weak self] dt in
                    guard let self else { return }
                    self.render(dt: Double(dt))
                    if !self.showsGiftBubbles || (self.heldGift == nil && !self.orbit.isMoving) { self.stopDisplayLink() }
                }
            }
        } else {
            stopDisplayLink()
        }
    }

    private func render(dt: Double) {
        if let table = viewportTable {
            syncViewport(with: table)
        }
        guard showsGiftBubbles else {
            for layer in layers.values { layer.hideDrop() }
            hideAvatarRim()
            avatar?.layer?.sublayerTransform = CATransform3DIdentity
            musicLighting?(0, .zero, .silence, [])
            return
        }
        let scale = orbitScale
        let area = motionBounds
        let origin = orbitPoint(area.origin)
        orbit.bounds = CGRect(x: origin.x, y: origin.y, width: area.width / scale, height: area.height / scale)
        orbit.center = .zero
        orbit.avatarRadius = avatarFrame.width / (2 * scale)
        let now = CACurrentMediaTime()
        let pulse = music.step(dt: dt, now: now)
        let fade = max(0, min(1, 2 * (1 - transitionFraction)))
        let groove = min(max(CGFloat(music.club), 0), 1) * fade * fade * (3 - 2 * fade)
        let night = hasColoredProfile ? groove : 0
        let beatScale = 1 + 0.05 * pulse.ripple(delay: 0) * groove
        avatar?.layer?.sublayerTransform = CATransform3DMakeScale(beatScale, beatScale, 1)
        var orbitPulse = pulse
        orbitPulse.on *= groove
        let orbitStep = heldGift?.isHidden == false ? 0 : dt
        let moments = orbit.step(dt: orbitStep, now: now, pulse: orbitPulse)
        let backingScale = window?.backingScaleFactor ?? System.backingScale
        let showsLens = !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let rimFrame = avatarFrame.insetBy(dx: -7, dy: -7)
        var lights: [Float] = []
        lights.reserveCapacity(moments.count * 7)
        let parent = viewportTable?.superview
        var clubLights: [Float] = []
        for var moment in moments {
            guard let layer = layers[moment.id] else { continue }
            let distance = hypot(moment.position.x, moment.position.y) * scale
            let delay = max(0, min(0.5, (distance - avatarFrame.width / 2) / 144))
            let suck = patternScaleValueAt(fraction: min(1, transitionFraction * 1.33), t: delay, reverse: false)
            let visible = (1 - suck) * (1 - suck)
            let orbitPosition = CGPoint(x: avatarFrame.midX + moment.position.x * scale * (1 - suck), y: avatarFrame.midY + moment.position.y * scale * (1 - suck))
            let radius = moment.radius * scale * (1 - 0.7 * suck)
            let clearance = layer.topClearance(moment, radius: radius, time: now, reduceMotion: orbit.reduceMotion)
            let host = displayHost(for: moment.z)
            let position = displayPosition(orbitPosition, in: host, viewport: area, clearance: clearance)
            if layer.superlayer !== host.layer {
                layer.removeFromSuperlayer()
                layer.attach(to: host)
            }
            layer.position = host.convert(position, from: self)
            layer.orbitPosition = moment.position
            layer.zPosition = moment.z
            if visible > 0.01, radius > 0.5 {
                let glow = moment.glow
                moment.glow = glow * (1 + 1.3 * night) + 0.25 * night
                layer.update(moment, radius: radius, scale: backingScale, opacity: visible, dt: dt, now: now,
                             reduceMotion: orbit.reduceMotion, showsLens: showsLens, host: host)
                let color = layer.lightColor
                let strength = Float(visible * (moment.z < 0 ? 0.55 : 1))
                lights.append(contentsOf: [Float(position.x - rimFrame.minX), Float(position.y - rimFrame.minY), Float(radius), color.x, color.y, color.z, strength])
                if night > 0.001, let parent {
                    let center = parent.convert(position, from: self)
                    clubLights.append(contentsOf: [Float(center.x), Float(center.y), Float(radius * visible), color.x, color.y, color.z, Float(glow)])
                }
            } else {
                layer.hideDrop()
            }
        }
        if lights.isEmpty {
            hideAvatarRim()
        } else {
            avatarRim?.isHidden = false
            avatarRim?.opacity = Float(1 - transitionFraction)
            avatarRim?.updateRim(frame: rimFrame.offsetBy(dx: -avatarFrame.minX, dy: -avatarFrame.minY), radius: avatarFrame.width / 2, scale: backingScale, lights: lights)
        }
        if let parent {
            musicLighting?(night, parent.convert(avatarFrame, from: self), pulse, clubLights)
        }
        let validIds = Set(moments.map(\.id))
        for id in Set(layers.keys).subtracting(validIds) {
            layers.removeValue(forKey: id)?.removeFromSuperlayer()
        }
    }

    private func hideAvatarRim() {
        avatarRim?.isHidden = true
        avatarRim?.clear()
    }

    private func openGift(_ iconLayer: GiftIconLayer) {
        guard let context, let peer, let window = window as? Window, let unique = iconLayer.gift.gift.unique else { return }
        let gift = iconLayer.gift
        let purpose = Star_TransactionPurpose.starGift(
            gift: gift.gift,
            convertStars: gift.convertStars,
            text: gift.text,
            entities: gift.entities,
            nameHidden: gift.nameHidden,
            savedToProfile: gift.savedToProfile,
            converted: false,
            fromProfile: true,
            upgraded: false,
            prepaidUpgradeHash: gift.prepaidUpgradeHash,
            transferStars: gift.transferStars,
            canExportDate: gift.canExportDate,
            reference: gift.reference,
            sender: gift.fromPeer,
            saverId: nil,
            canTransferDate: gift.canTransferDate,
            canResaleDate: gift.canResaleDate,
            dropOriginalDetailsStars: gift.dropOriginalDetailsStars,
            canUpgrade: gift.canUpgrade,
            number: gift.number,
            isRefunded: gift.isRefunded,
            canCraftAt: gift.canCraftAt,
            craftChancePermille: unique.craftChancePermille,
            upgradeStars: gift.upgradeStars
        )
        showModal(with: StarGift_Nft_Controller(context: context, gift: gift.gift, source: .quickLook(peer, unique), purpose: purpose, giftsContext: self.giftsContext, pinnedInfo: gift.reference.flatMap { .init(pinnedInfo: gift.pinnedToTop, reference: $0) }), for: window, morphSource: { [weak self, weak iconLayer] in
            guard let iconLayer else { return nil }
            return self?.giftMorphSource.resolve(gift: iconLayer, id: unique.slug)
        })
    }

    func willAnimateIn() {
        scheduledAnimateIn = true
        refresh()
    }

    func animateIn() {
        scheduledAnimateIn = false
        refresh()
        guard !orbit.reduceMotion else { return }
        let center = CGPoint(x: avatarFrame.midX, y: avatarFrame.midY)
        for layer in layers.values {
            let host = displayHost(for: layer.zPosition)
            layer.animatePosition(from: host.convert(center, from: self), to: layer.position, duration: 0.30, additive: false)
        }
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    deinit {
        stopDisplayLink()
        giftsDisposable?.dispose()
        musicSubscription.dispose()
        NotificationCenter.default.removeObserver(self)
        giftMorphSource.removeFromSuperview()
        foreground.removeFromSuperview()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}

private final class PeerInfoHeadView<Context: AccountContextProtocol> : GeneralContainableRowView {
    private let photoContainer = Control(frame: NSMakeRect(0, 20, 120, 120))
    private let photoView: AvatarStoryControl = AvatarStoryControl(font: .avatar(30), size: NSMakeSize(120, 120))
    private var expandedPhotoView: TransformImageView?
    private var expandedPhotoResourceId: MediaResourceId?
    private var expandedClipView: View?
    private var collapsingClipView: View?
    private var expandedBlurView: View?
    private let expandedBlurDisposable = MetaDisposable()
    private var liveStreamView: ImageView?
    private var photoVideoView: MediaPlayerView?
    private var photoVideoPlayer: MediaPlayer?
    
   
    private var musicView: PeerInfoMusicView?
    private var preloadedWalletCard: WalletCard?
    private var balanceView: PeerInfoBalanceView?

    private let backgroundView = PeerInfoBackgroundView(frame: .zero)
    
    private var emojiSpawn: PeerInfoSpawnEmojiView?
    private var uniqueBackground: UniqueGiftBackgroundView?
    private var uniqueBackgroundContent: UniqueGiftBackgroundContent?
    private let spawnGiftsView: SpawnGiftsView = .init(frame: .zero)
    
    private let inlineIdentity = PeerInfoHeaderIdentityView(frame: .zero)
    

    private let actionsView = View()
    private var actionsLayoutWidth: CGFloat?
    private weak var giftTooltip: ShimmerTooltipView?
    private var didRunGiftStatusIntro = false
    private var photoEditableView: PeerInfoPhotoEditableView?
    
    private var listener: TableScrollListener!
    
    
    private var photoImportGeneration: UInt64 = 0
    private var activeDragging: Bool = false {
        didSet {
            self.item?.noteHeightOfRow(animated: true)
        }
    }
    
    override func updateColors() {
        super.updateColors()
        guard let item = item as? PeerInfoHeadItem<Context> else {
            return
        }
        self.backgroundView.gradient = item.backgroundGradient
        self.backgroundView.usesProfileGradient = item.usesProfileLayout
    }
 

    
    override var backdorColor: NSColor {
        return item is PeerInfoHeadItem<Context> ? .clear : super.backdorColor
    }
    
    var morphAvatar: NSView? {
        return photoView.isHidden ? nil : photoContainer
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        
        photoView.setFrameSize(NSMakeSize(120, 120))

        
        
        addSubview(backgroundView)
        
        photoContainer.addSubview(photoView)
        
        photoContainer.layer?.masksToBounds = false
        actionsView.layer?.masksToBounds = false

        addSubview(spawnGiftsView)
        spawnGiftsView.addSubview(photoContainer)
        spawnGiftsView.attachAvatarRim(to: photoContainer)
        spawnGiftsView.musicLighting = { [weak self] night, avatar, pulse, lights in
            guard let item = self?.item as? PeerInfoHeadItem<Context>,
                  let view = item.table?.superview as? PeerInfoView<Context> else { return }
            view.setProfileMusicLighting(night: night, avatar: avatar, pulse: pulse, lights: lights)
        }
        addSubview(inlineIdentity)
        addSubview(actionsView)
        
        
        
        listener = .init(dispatchWhenVisibleRangeUpdated: false, { [weak self] position in
            self?.updateSpawnerFraction()
        })
       
        
        
        
        photoView.userInteractionEnabled = false
        
        photoContainer.set(handler: { [weak self] _ in
            if let item = self?.item as? PeerInfoHeadItem<Context> {
                if let stories = item.stories, !stories.items.isEmpty {
                    item.openPeerStory()
                } else if let peer = item.peer, peer.largeProfileImage != nil, self?.topicPhotoView == nil {
                    showPhotosGallery(context: item.context, peerId: peer.id, firstStableId: item.stableId, item.table, nil)
                }
            }
        }, for: .Click)
        
        photoContainer.contextMenu = { [weak self] in
            if let item = self?.item as? PeerInfoHeadItem<Context>, let stories = item.stories, !stories.items.isEmpty {
                let menu = ContextMenu()
                menu.addItem(ContextMenuItem(strings().peerInfoContextOpenPhoto, handler: { [weak item] in
                    if let item = item {
                        if let peer = item.peer, let _ = peer.largeProfileImage {
                            showPhotosGallery(context: item.context, peerId: peer.id, firstStableId: item.stableId, item.table, nil)
                        }
                    }
                }, itemImage: MenuAnimation.menu_shared_media.value))
                return menu
            }
            return nil
        }
        
        
        registerForDraggedTypes([.tiff, .string, .kUrl, .kFileUrl])
        
        layout()
    }
    
    private var isTogglingAvatar = false
    private var avatarGestureStartOffset: CGFloat?
    private var avatarGestureDidExpand = false
    private var avatarGestureDidCollapse = false
    private var avatarGestureCollapseBaseline: CGFloat?
    private var avatarGestureHorizontal = false
    private var avatarGestureLastScrolledTime: CFTimeInterval = 0
    private var avatarGestureOvershoot = false
    private var avatarPullProgress: CGFloat = 0
    private let avatarPullDistance: CGFloat = 12
    private var avatarGestureObservers: [NSObjectProtocol] = []
    private weak var avatarGestureTable: TableView?
    private weak var avatarScrollHandlerWindow: Window?

    private func setAvatarExpanded(_ expanded: Bool) {
        guard !isTogglingAvatar, let item = self.item as? PeerInfoHeadItem<Context>, item.isAvatarExpanded != expanded else {
            return
        }
        isTogglingAvatar = true
        photoContainer.layer?.removeAnimation(forKey: "transform")
        item.isAvatarExpanded = expanded
        item.noteHeightOfRow(animated: true)
        item.arguments.avatarExpandedDidChange?()
        delay(0.35) { [weak self, weak item] in
            self?.isTogglingAvatar = false
            self?.updateSpawnerFraction()
            item?.arguments.avatarExpandedDidChange?()
        }
    }

    private func updateCollapsedPhotoVisibility() {
        guard let item = self.item as? PeerInfoHeadItem<Context> else {
            return
        }
        photoView.isHidden = item.isTopic || (item.isAvatarExpanded && expandedPhotoView?.hasImage == true)
    }

    private func collapsedPhotoCornerRadius(_ item: PeerInfoHeadItem<Context>) -> CGFloat {
        return item.isForum ? photoView.frame.height / 3 : photoView.frame.height / 2
    }

    private func updateExpandedPhoto(_ item: PeerInfoHeadItem<Context>, animated: Bool) {
        let expanded = item.isAvatarExpanded
        let circleRadius = collapsedPhotoCornerRadius(item)
        if expanded, let peer = item.peer {
            if self.expandedClipView == nil {
                let clipView = View(frame: photoContainer.bounds)
                clipView.layer?.masksToBounds = true
                clipView.layer?.mask = expandedPhotoFade(sharp: true)
                photoContainer.layer?.mask = expandedPhotoFade(sharp: false)
                let blurView = View(frame: photoContainer.bounds)
                blurView.isEventLess = true
                blurView.layer?.contentsGravity = .resize
                blurView.layer?.masksToBounds = true
                photoContainer.addSubview(blurView)
                self.expandedBlurView = blurView
                if animated {
                    blurView.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
                }

                photoContainer.addSubview(clipView)
                self.expandedClipView = clipView

                let photoView = TransformImageView(frame: clipView.bounds)
                clipView.addSubview(photoView)
                self.expandedPhotoView = photoView
                self.expandedPhotoResourceId = nil

                if animated {
                    clipView.layer?.animate(from: NSNumber(value: Float(circleRadius)), to: NSNumber(value: 0), keyPath: "cornerRadius", timingFunction: .easeOut, duration: 0.25)
                }
                clipView.layer?.cornerRadius = 0
            }
            let resourceId = peer.largeProfileImage?.resource.id
            if let photoView = self.expandedPhotoView, let blurView = self.expandedBlurView, resourceId != self.expandedPhotoResourceId {
                self.expandedPhotoResourceId = resourceId

                let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: peer.profileImageRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                let reference: ImageMediaReference
                if let peerReference = PeerReference(peer) {
                    reference = .avatarList(peer: peerReference, media: image)
                } else {
                    reference = .standalone(media: image)
                }
                photoView.imageUpdated = { [weak self] _ in
                    self?.updateCollapsedPhotoVisibility()
                }
                photoView.setSignal(chatMessagePhoto(account: item.context.account, imageReference: reference, scale: backingScaleFactor))

                blurView.layer?.contents = nil
                if let resource = peer.largeProfileImage?.resource {
                    let signal = item.context.account.postbox.mediaBox.resourceData(resource)
                        |> filter { $0.complete }
                        |> take(1)
                        |> mapToSignal { data -> Signal<CGImage?, NoError> in
                            return Signal { subscriber in
                                subscriber.putNext(expandedPhotoBlur(path: data.storagePath))
                                subscriber.putCompletion()
                                return EmptyDisposable
                            } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue))
                        }
                        |> deliverOnMainQueue
                    expandedBlurDisposable.set(signal.start(next: { [weak blurView] blurred in
                        blurView?.layer?.contents = blurred
                    }))
                } else {
                    expandedBlurDisposable.set(nil)
                }
            }
        } else {
            photoContainer.layer?.mask = nil
            if let clipView = self.expandedClipView {
                clipView.layer?.mask = nil
                self.expandedClipView = nil
                self.expandedPhotoView = nil
                if animated {
                    self.collapsingClipView = clipView
                    clipView.layer?.animate(from: NSNumber(value: 0), to: NSNumber(value: Float(circleRadius)), keyPath: "cornerRadius", timingFunction: .easeOut, duration: 0.25)
                    clipView.layer?.cornerRadius = circleRadius
                    delay(0.3) { [weak self, weak clipView] in
                        clipView?.removeFromSuperview()
                        if self?.collapsingClipView === clipView {
                            self?.collapsingClipView = nil
                        }
                    }
                } else {
                    clipView.removeFromSuperview()
                }
            }
            expandedBlurDisposable.set(nil)
            if let view = self.expandedBlurView {
                performSubviewRemoval(view, animated: false)
                self.expandedBlurView = nil
            }
        }
        photoVideoView?.isHidden = expanded
        updatePlayerIfNeeded()
        emojiSpawn?.isHidden = expanded
    }

    private func profilePatternHost(for item: PeerInfoHeadItem<Context>) -> View? {
        guard item.usesProfileCover else { return nil }
        return (item.table?.superview as? PeerInfoView<Context>)?.profilePatternView
    }

    private func updateSpawnerFraction() {
        spawnGiftsView.updateViewport(in: (item as? PeerInfoHeadItem<Context>)?.table)
        if let item = self.item as? PeerInfoHeadItem<Context>, let table = item.table {
            if item.isAvatarExpanded, !isTogglingAvatar, !table.liveScrolling, table.documentOffset.y > 30 {
                setAvatarExpanded(false)
            }
            if table.verticalScrollElasticity == .allowed, item.isAvatarExpanded || table.documentOffset.y > 0 {
                updateAvatarScrollElasticity(allowBounce: false)
            }
            let position = table.scrollPosition().current
            let y = position.rect.minY - table.frame.height
            let clamp = min(max(0, y), item.height)
            let photoFraction = min(1, (clamp / item.height))

            if let emojiSpawn {
                if let page = table.superview as? PeerInfoView<Context>,
                   emojiSpawn.superview === page.profilePatternView,
                   isDescendant(of: table) {
                    emojiSpawn.updateProfilePattern(around: photoContainer, scrollOffset: table.liveDocumentOffset.y, headerHeight: item.height)
                } else {
                    emojiSpawn.fraction = min(1, photoFraction + 0.3)
                }
            }
            self.uniqueBackground?.patternTransitionFraction = photoFraction
            
            var scale = 1 + avatarPullProgress * 0.15
            if self.emojiSpawn != nil || self.uniqueBackground != nil, !item.isAvatarExpanded {
                scale *= 1 - photoFraction
            }
            var tr = CATransform3DIdentity
            tr = CATransform3DTranslate(tr, photoContainer.frame.width / 2, photoContainer.frame.height / 2, 0)
            tr = CATransform3DScale(tr, scale, scale, 1)
            tr = CATransform3DTranslate(tr, -photoContainer.frame.width / 2, -photoContainer.frame.height / 2, 0)
            photoContainer.layer?.transform = scale == 1 ? CATransform3DIdentity : tr

            if let peer = item.peer, let giftsContext = item.giftsContext {
                let scroll = max(0, table.documentOffset.y)
                let dropFraction = item.editing || item.isAvatarExpanded || peer.isBot ? 1 : min(1, scroll / 97.2)
                spawnGiftsView.hasColoredProfile = item.colorfulProfile
                spawnGiftsView.update(context: item.context, giftsContext: giftsContext, peer: .init(peer), avatarTransitionFraction: dropFraction)
            } else {
                spawnGiftsView.resetGifts()
            }
        } else {
            spawnGiftsView.resetGifts()
        }
    }
    
    override public func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard activeDragging, let item = item as? PeerInfoHeadItem<Context> else { return false }
        activeDragging = false
        photoImportGeneration &+= 1
        let generation = photoImportGeneration
        isolatedImage(pasteboard: sender.draggingPasteboard) { [weak self, weak item] image in
            guard let self, let item, self.window != nil, self.item === item, self.photoImportGeneration == generation, let image else { return }
            item.updatePhoto(image, self.photoEditableView)
        }
        return true
    }

    override public func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let item = item as? PeerInfoHeadItem<Context>, !item.editing, let peer = item.peer, peer.groupAccess.canEditGroupInfo {
            if sender.draggingPasteboard.availableType(from: [.tiff, .png]) != nil {
                activeDragging = true
            } else if let list = sender.draggingPasteboard.propertyList(forType: .kFilenames) as? [String] {
                let files = list.filter { path in
                    guard let size = fs(path) else { return false }
                    return size <= 5 * 1024 * 1024
                }
                activeDragging = files.count == 1 && isImportableImageFile(URL(fileURLWithPath: files[0]))
            } else {
                activeDragging = false
            }
        } else {
            activeDragging = false
        }
        return .generic
    }
    override public func draggingExited(_ sender: NSDraggingInfo?) {
        activeDragging = false
    }
    public override func draggingEnded(_ sender: NSDraggingInfo) {
        activeDragging = false
    }
    
    @objc func updatePlayerIfNeeded() {
        let accept = window != nil && window!.isKeyWindow && !NSIsEmptyRect(visibleRect) && !isDynamicContentLocked && (self.item as? PeerInfoHeadItem<Context>)?.isAvatarExpanded != true
        if let photoVideoPlayer = photoVideoPlayer {
            if accept {
                photoVideoPlayer.play()
            } else {
                photoVideoPlayer.pause()
            }
        }
    }
    
    override func addAccesoryOnCopiedView(innerId: AnyHashable, view: NSView) {
        photoVideoPlayer?.seek(timestamp: 0)
    }
    
    override func viewDidUpdatedDynamicContent() {
        super.viewDidUpdatedDynamicContent()
        updatePlayerIfNeeded()
    }
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateListeners()
        updatePlayerIfNeeded()
        updateAnimatableContent()
    }

    private func updateAvatarScrollElasticity(allowBounce: Bool) {
        guard let item = self.item as? PeerInfoHeadItem<Context>, let table = item.table else {
            return
        }
        let offset = table.documentOffset.y
        let elasticity: NSScrollView.Elasticity = allowBounce && item.canExpandAvatar && !item.isAvatarExpanded && offset <= 0 ? .allowed : .none
        if table.verticalScrollElasticity != elasticity, elasticity == .allowed || offset >= 0 {
            table.verticalScrollElasticity = elasticity
        }
    }

    private func avatarGestureStarted() {
        updateAvatarScrollElasticity(allowBounce: true)
        let offset = (self.item as? PeerInfoHeadItem<Context>)?.table?.documentOffset.y
        avatarGestureStartOffset = offset
        avatarGestureDidExpand = false
        avatarGestureDidCollapse = false
        avatarGestureCollapseBaseline = nil
    }

    private func avatarGestureChanged() {
        guard let startOffset = avatarGestureStartOffset, let item = self.item as? PeerInfoHeadItem<Context>, let table = item.table else {
            return
        }
        let offset = table.documentOffset.y
        let now = CACurrentMediaTime()
        if offset > 5 {
            avatarGestureLastScrolledTime = now
        }
        if offset >= 0 {
            avatarGestureOvershoot = false
        } else if now - avatarGestureLastScrolledTime < 0.15 {
            avatarGestureOvershoot = true
        }
        if avatarGestureDidCollapse, offset > 30 {
            avatarGestureDidCollapse = false
            avatarGestureDidExpand = false
            avatarGestureCollapseBaseline = nil
        }
        guard !avatarGestureDidCollapse, !isTogglingAvatar, !avatarGestureHorizontal else {
            return
        }
        if item.isAvatarExpanded {
            if avatarGestureDidExpand {
                guard let baseline = avatarGestureCollapseBaseline else {
                    avatarGestureCollapseBaseline = offset
                    return
                }
                if offset - baseline > 30 {
                    toggleAvatarByGesture(false)
                }
            } else if offset - max(startOffset, 0) > 4 {
                toggleAvatarByGesture(false)
            }
        } else if !avatarGestureDidExpand, !avatarGestureOvershoot, item.canExpandAvatar {
            let progress = min(max(-offset / avatarPullDistance, 0), 1)
            if progress >= 1 {
                toggleAvatarByGesture(true)
            } else if progress != avatarPullProgress {
                avatarPullProgress = progress
                updateSpawnerFraction()
            }
        }
    }

    private func avatarGestureEnded() {
        avatarGestureStartOffset = nil
        resetAvatarPull(animated: true)
    }

    private func toggleAvatarByGesture(_ expanded: Bool) {
        if expanded {
            avatarGestureDidExpand = true
        } else {
            avatarGestureDidCollapse = true
        }
        resetAvatarPull(animated: false)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
        setAvatarExpanded(expanded)
    }

    private func resetAvatarPull(animated: Bool) {
        guard avatarPullProgress > 0 else {
            return
        }
        let scale = 1 + avatarPullProgress * 0.15
        avatarPullProgress = 0
        updateSpawnerFraction()
        if animated {
            photoContainer.layer?.animateScaleCenter(from: scale, to: 1, duration: 0.2, timingFunction: .easeOut)
        }
    }

    private func updateAvatarGestureObservers() {
        let table = item?.table
        if table === avatarGestureTable, !avatarGestureObservers.isEmpty {
            return
        }
        removeAvatarGestureObservers()
        guard let table else {
            return
        }
        avatarGestureTable = table
        updateAvatarScrollElasticity(allowBounce: true)
        let center = NotificationCenter.default
        avatarGestureObservers = [
            center.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: table, queue: nil, using: { [weak self] _ in
                self?.avatarGestureStarted()
            }),
            center.addObserver(forName: NSScrollView.didLiveScrollNotification, object: table, queue: nil, using: { [weak self] _ in
                self?.avatarGestureChanged()
            }),
            center.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: table, queue: nil, using: { [weak self] _ in
                self?.avatarGestureEnded()
            })
        ]
    }

    private func installAvatarScrollHandlerIfNeeded() {
        guard let window = self.window as? Window, avatarScrollHandlerWindow !== window else {
            return
        }
        avatarScrollHandlerWindow = window
        window.set(mouseHandler: { [weak self] event in
            guard let self, let item = self.item as? PeerInfoHeadItem<Context>, let table = item.table else {
                return .rejected
            }
            if event.phase == .began {
                self.avatarGestureHorizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            }
            guard NSPointInRect(table.convert(event.locationInWindow, from: nil), table.bounds) else {
                return .rejected
            }
            if event.phase == .began {
                self.avatarGestureStarted()
            }
            guard let contentView = window.contentView, let hit = contentView.hitTest(contentView.convert(event.locationInWindow, from: nil)), hit.isDescendant(of: table) else {
                return .rejected
            }
            if event.phase == .began {
                if !self.avatarGestureHorizontal, event.scrollingDeltaY < 0, item.isAvatarExpanded, !self.isTogglingAvatar {
                    self.toggleAvatarByGesture(false)
                }
            }
            guard !event.hasPreciseScrollingDeltas, abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX), item.canExpandAvatar else {
                return .rejected
            }
            if item.isAvatarExpanded {
                if event.scrollingDeltaY < 0 {
                    self.setAvatarExpanded(false)
                }
            } else if event.scrollingDeltaY > 0, table.documentOffset.y <= 0 {
                self.setAvatarExpanded(true)
            }
            return .rejected
        }, with: self, for: .scrollWheel, priority: .supreme)
    }

    private func removeAvatarGestureObservers() {
        for observer in avatarGestureObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        avatarGestureObservers = []
        avatarGestureTable = nil
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        let table = item?.table
        if let table, emojiSpawn != nil, isDescendant(of: table) {
            updateSpawnerFraction()
        } else {
            spawnGiftsView.updateViewport(in: table)
        }
        updateListeners()
        updatePlayerIfNeeded()
        updateAnimatableContent()

    }
    
    func updateListeners() {
        if let window = window {
            NotificationCenter.default.removeObserver(self)
            NotificationCenter.default.addObserver(self, selector: #selector(updatePlayerIfNeeded), name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(updatePlayerIfNeeded), name: NSWindow.didResignKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(updatePlayerIfNeeded), name: NSView.boundsDidChangeNotification, object: item?.table?.clipView)
            NotificationCenter.default.addObserver(self, selector: #selector(updatePlayerIfNeeded), name: NSView.boundsDidChangeNotification, object: self)
            NotificationCenter.default.addObserver(self, selector: #selector(updatePlayerIfNeeded), name: NSView.frameDidChangeNotification, object: item?.table?.view)
        } else {
            removeNotificationListeners()
        }
        updateAvatarGestureObservers()
        installAvatarScrollHandlerIfNeeded()
    }
    
    func removeNotificationListeners() {
        NotificationCenter.default.removeObserver(self)
    }
    
    deinit {
        removeNotificationListeners()
        removeAvatarGestureObservers()
        expandedBlurDisposable.dispose()
        emojiSpawn?.removeFromSuperview()
    }
    
    
    override var maxBlockWidth: CGFloat {
        if let item = item as? PeerInfoHeadItem<Context>, item.usesCompactDetachedHeader {
            return frame.width
        }
        return super.maxBlockWidth
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        if let item = item as? PeerInfoHeadItem<Context>, item.usesCompactDetachedHeader {
            containerView.setCorners([], animated: transition.isAnimated, frame: containerView.frame)
        }
        
        let backgroundTop: CGFloat = (item as? PeerInfoHeadItem<Context>)?.usesProfileLayout == true ? -containerView.frame.minY : -110
        transition.updateFrame(view: backgroundView, frame: NSRect(x: 0, y: backgroundTop, width: containerView.frame.width, height: containerView.frame.height - backgroundTop))
        backgroundView.updateLayout(size: backgroundView.frame.size, transition: transition)
        
        transition.updateFrame(view: spawnGiftsView, frame: NSRect(origin: .zero, size: containerView.frame.size))

        guard let item = item as? PeerInfoHeadItem<Context> else {
            return
        }

        if actionsLayoutWidth != containerView.frame.width {
            layoutActionItems(item.items, animated: false)
        }
        let collapsedPhotoFrame = NSMakeRect(floorToScreenPixels(backingScaleFactor, (containerView.frame.width - 120) / 2), item.collapsedAvatarTop, 120, 120)
        let photoSize = item.isAvatarExpanded ? NSSize(width: containerView.frame.width, height: item.expandedAvatarHeight) : collapsedPhotoFrame.size
        let photoContainerFrame = item.isAvatarExpanded
            ? NSRect(x: 0, y: 0, width: photoSize.width, height: expandedPhotoBlurHeight(for: photoSize.height))
            : collapsedPhotoFrame
        transition.updateFrame(view: photoContainer, frame: photoContainerFrame)
        if let mask = photoContainer.layer?.mask {
            transition.updateFrame(layer: mask, frame: photoContainerFrame.size.bounds)
        }
        let photoDimensions = item.peer?.largeProfileImage?.dimensions.size ?? NSMakeSize(640, 640)
        if let clipView = expandedClipView {
            let size = photoSize
            let fitted = photoDimensions.aspectFitted(size)
            let frame = NSMakeRect(floorToScreenPixels(backingScaleFactor, (size.width - fitted.width) / 2), floorToScreenPixels(backingScaleFactor, (size.height - fitted.height) / 2), fitted.width, fitted.height)
            transition.updateFrame(view: clipView, frame: frame)
            if let mask = clipView.layer?.mask {
                transition.updateFrame(layer: mask, frame: fitted.bounds)
            }
            if let view = expandedBlurView {
                let blurWidth = max(size.width, fitted.width * 2)
                transition.updateFrame(view: view, frame: NSRect(x: (size.width - blurWidth) / 2, y: 0, width: blurWidth, height: photoContainerFrame.height))
            }
            if let photoView = expandedPhotoView {
                transition.updateFrame(view: photoView, frame: fitted.bounds)
                photoView.set(arguments: TransformImageArguments(corners: ImageCorners(), imageSize: fitted, boundingSize: fitted, intrinsicInsets: NSEdgeInsets()))
            }
        }
        if let clipView = collapsingClipView {
            let bounds = photoContainerFrame.size.bounds
            transition.updateFrame(view: clipView, frame: bounds)
            if let photoView = clipView.subviews.first as? TransformImageView {
                transition.updateFrame(view: photoView, frame: bounds)
                photoView.set(arguments: TransformImageArguments(corners: ImageCorners(), imageSize: bounds.size, boundingSize: bounds.size, intrinsicInsets: NSEdgeInsets()))
            }
        }
        if let uniqueBackground, let content = uniqueBackgroundContent {
            let backgroundFrame = NSRect(x: 0, y: -110, width: containerView.frame.width, height: containerView.frame.height + 110)
            transition.updateFrame(view: uniqueBackground, frame: backgroundFrame)
            let avatarCenter = NSMakePoint(backgroundFrame.width / 2, collapsedPhotoFrame.midY - backgroundFrame.minY)
            uniqueBackground.update(context: item.context, content: content, style: .profile(avatarCenter: avatarCenter, avatarSize: collapsedPhotoFrame.width, defaultHeight: containerView.frame.height, gradientCenter: NSMakePoint(0.5, 0.45)))
        }
        transition.updateFrame(view: photoView, frame: photoView.frame.size.centered(in: photoSize.bounds))
        if let editable = photoEditableView {
            transition.updateFrame(view: editable, frame: editable.centerFrame())
        }
        
        if let liveStreamView {
            transition.updateFrame(view: liveStreamView, frame: liveStreamView.centerFrameX(y: photoSize.height - floorToScreenPixels(liveStreamView.frame.height * 0.7)))
        }

        if let emoji = emojiSpawn {
            if let host = profilePatternHost(for: item) {
                emoji.placeProfilePattern(in: host, transition: transition)
            } else {
                if emoji.superview !== containerView {
                    emoji.removeFromSuperview()
                    addSubview(emoji, positioned: .above, relativeTo: backgroundView)
                }
                emoji.patternCenter = nil
                transition.updateFrame(view: emoji, frame: emoji.centerFrameX(y: 20))
            }
        }

        let profileStack = item.profileHeaderStack
        if !inlineIdentity.isHidden {
            let nameCenterY: CGFloat
            let statusCenterY: CGFloat
            if item.usesProfileLayout {
                nameCenterY = profileStack.nameCenterY
                statusCenterY = profileStack.statusCenterY
            } else {
                let nameTop = item.isTopic ? photoContainer.frame.maxY - 12 : photoContainer.frame.maxY + item.viewType.innerInset.top
                nameCenterY = nameTop + inlineIdentity.nameHeight / 2
                statusCenterY = nameTop + inlineIdentity.nameHeight + (item.isTopic ? 4 : 0) + inlineIdentity.statusHeight / 2
            }
            inlineIdentity.place(centerX: containerView.bounds.midX, nameCenterY: nameCenterY, statusCenterY: statusCenterY, transition: transition)
        }

        let actionsY: CGFloat
        if item.usesProfileLayout {
            actionsY = profileStack.actionsY
        } else {
            actionsY = containerView.frame.height - actionsView.frame.height - (item.nameColor != nil ? 16 : 0) - (item.hasProfileStrip ? PeerInfoMusicView.height(colorful: item.colorfulProfile) + (item.nameColor == nil ? 16 : -4) : 0)
        }
        transition.updateFrame(view: actionsView, frame: actionsView.centerFrameX(y: actionsY))

        if let photo = topicPhotoView {
            let photoX = floorToScreenPixels(backingScaleFactor, photoContainer.frame.width - item.photoDimension) / 2
            let photoY = floorToScreenPixels(backingScaleFactor, photoContainer.frame.height - item.photoDimension) / 2
            let frame = NSRect(x: photoX, y: photoY, width: item.photoDimension, height: item.photoDimension)
            transition.updateFrame(view: photo, frame: frame)
        }

        if let balanceView {
            let size = balanceView.size
            let frame: NSRect
            if item.usesProfileLayout {
                frame = NSMakeRect(floor((containerView.frame.width - size.width) / 2), profileStack.balanceY, size.width, size.height)
            } else {
                frame = NSMakeRect(floor((containerView.frame.width - size.width) / 2), inlineIdentity.frame.maxY + PeerInfoBalanceView.spacing, size.width, size.height)
            }
            let balanceTransition: ContainedViewLayoutTransition = balanceView.frame.isEmpty ? .immediate : transition
            balanceTransition.updateFrame(view: balanceView, frame: frame)
        }
        if let musicView {
            let stripHeight = PeerInfoMusicView.height(colorful: item.colorfulProfile)
            if item.usesProfileLayout {
                let width = min(PeerInfoCardAppearance.cardWidth(for: min(containerView.frame.width, item.profileBandWidth)), musicView.contentWidth)
                musicView.place(in: NSMakeRect(floor((containerView.frame.width - width) / 2), profileStack.musicY, width, PeerInfoMusicView.height(colorful: true)), transition: transition)
            } else {
                transition.updateFrame(view: musicView, frame: NSMakeRect(0, containerView.frame.height - stripHeight, containerView.frame.width, stripHeight))
            }
        }

        updateSpawnGiftsGeometry()
        layoutGiftTooltip()
    }
    
    private func runGiftStatusIntroIfNeeded(_ item: PeerInfoHeadItem<Context>) {
        guard item.giftStatusTitle != nil else {
            giftTooltip?.hide()
            return
        }
        guard !didRunGiftStatusIntro else {
            return
        }
        didRunGiftStatusIntro = true
        emojiSpawn?.animateIn(delay: giftStatusCoverIntroDelay)
        spawnGiftsView.willAnimateIn()
        delay(giftStatusCoverIntroDelay) { [weak self] in
            self?.spawnGiftsView.animateIn()
        }
        delay(giftStatusTooltipDelay) { [weak self] in
            self?.showGiftTooltip()
        }
    }
    
    private var giftTooltipAnchor: NSRect? {
        guard let item = self.item as? PeerInfoHeadItem<Context> else { return nil }
        let identity = item.canPinProfileIdentity
            ? (item.table?.superview as? PeerInfoView<Context>)?.profileIdentity ?? inlineIdentity
            : inlineIdentity
        return identity.badgeFrame(in: containerView)
    }
    
    private func showGiftTooltip() {
        guard let item = self.item as? PeerInfoHeadItem<Context>, let title = item.giftStatusTitle, let anchor = giftTooltipAnchor, window != nil, !visibleRect.isEmpty else {
            return
        }
        let tooltip = ShimmerTooltipView(text: .initialize(string: title, color: .white, font: .semibold(11)), color: item.giftTooltipColor)
        tooltip.show(in: containerView, pointingAt: anchor)
        giftTooltip = tooltip
    }
    
    private func layoutGiftTooltip() {
        if let tooltip = giftTooltip, let anchor = giftTooltipAnchor {
            tooltip.update(anchor: anchor)
        }
    }
    
    private func updateSpawnGiftsGeometry() {
        let size = containerView.frame.size
        guard size.width > 0, size.height > 0 else {
            return
        }
        
        spawnGiftsView.avatarFrame = photoContainer.frame
        updateSpawnerFraction()
    }

    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func _actionItemWidth(_ items: [ActionItem]) -> CGFloat {
        guard let item = self.item as? PeerInfoHeadItem<Context> else {
            return 0
        }

        let actionItemInset = ActionItem.actionItemInsetWidth(isColorfull: item.nameColor != nil)
        let isDetachedProfile = item.usesCompactDetachedHeader
        let sideInset: CGFloat = isDetachedProfile ? DetachedWindowHeaderLayout.sideInset * 2 : 14
        let width = (item.blockWidth - sideInset - item.inset.left - item.inset.right - (actionItemInset * CGFloat(items.count - 1)))
        let buttonWidth = width / CGFloat(items.count)

        return isDetachedProfile ? buttonWidth : min(170, buttonWidth)
    }
    
    private func layoutActionItems(_ items: [ActionItem], animated: Bool) {
        actionsLayoutWidth = containerView.frame.width
        
        if !items.isEmpty, let rowItem = self.item as? PeerInfoHeadItem<Context> {
            while actionsView.subviews.count > items.count {
                actionsView.subviews.removeLast()
            }
            while actionsView.subviews.count < items.count {
                actionsView.addSubview(ActionButton(frame: .zero))
            }
            
            let gaps = CGFloat(items.count - 1)
            let actionItemWidth: CGFloat
            let actionItemInset: CGFloat
            let rowHeight: CGFloat
            if rowItem.usesProfileLayout {
                let circle = ActionButton.profileCircleSize
                let preferredGap: CGFloat = items.count <= 3 ? 42 : items.count == 4 ? 30 : 21
                let availableGap = (rowItem.profileBandWidth - 32 - CGFloat(items.count) * circle) / max(1, gaps)
                let pitch = circle + min(preferredGap, max(0, availableGap))
                actionItemWidth = min(74, pitch)
                actionItemInset = pitch - actionItemWidth
                rowHeight = ActionButton.profileHeight
            } else {
                actionItemWidth = _actionItemWidth(items)
                actionItemInset = ActionItem.actionItemInsetWidth(isColorfull: rowItem.nameColor != nil)
                rowHeight = items.map(\.size.height).max() ?? 0
            }
            actionsView.change(size: NSMakeSize(actionItemWidth * CGFloat(items.count) + gaps * actionItemInset, rowHeight), animated: animated)

            var x: CGFloat = 0
            let useGlass = System.liquidGlass && rowItem.usesProfileLayout && rowItem.colorfulProfile
            let buttonColor = rowItem.actionColor
            let profileStack = rowItem.profileHeaderStack

            for (i, item) in items.enumerated() {
                let view = actionsView.subviews[i] as! ActionButton
                let profileInk: NSColor? = rowItem.usesProfileLayout ? rowItem.textColor : nil
                let tint: NSColor?
                if rowItem.colorfulProfile {
                    let y = profileStack.actionsY + rowItem.inset.top + ActionButton.profileCircleSize / 2
                    tint = PeerInfoCardAppearance.controlTint(backgroundView.profileGradientColor(at: y))
                } else {
                    tint = nil
                }
                view.updateAndLayout(item: item, bgColor: buttonColor, useGlass: useGlass, profileInk: profileInk, profileColumnWidth: actionItemWidth, profileTint: tint)
                if item.subItems?.isEmpty == false, let menu = view.contextMenu {
                    let screen: AnalyticsScreen = rowItem.threadId != nil ? .peerInfoTopic : .peerInfo
                    view.contextMenu = {
                        let via: AnalyticsValues.Via = NSApp.currentEvent?.type == .rightMouseDown ? .rightClick : .click
                        Analytics.shared.send(AnalyticsEvents.menuOpen(menu: .peerInfoMore, screen: screen, via: via))
                        return menu()
                    }
                }
                view.setFrameSize(NSMakeSize(actionItemWidth, rowHeight))
                view.change(pos: NSMakePoint(x, 0), animated: false)
                x += actionItemWidth + actionItemInset
            }
            
        } else {
            actionsView.removeAllSubviews()
        }
        
    }
    
    private var videoRepresentation: TelegramMediaImage.VideoRepresentation?
    
    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? PeerInfoHeadItem<Context> else {
            return
        }
        
        if item.arguments.isAvatarExpanded && !item.canExpandAvatar {
            item.arguments.isAvatarExpanded = false
        }
        
        item.table?.addScroll(listener: listener)
        
        if let monoforum = peerViewMonoforumMainPeer(item.peerView), let peer = item.effectivePeer, item.threadPeer == nil {
            photoView.setState(account: item.context.account, state: .PeerAvatar(peer, TelegramUtilsHooks.shared.peerLetters(monoforum), monoforum.smallProfileImage, monoforum.namePeerColor, nil, nil, true, nil))
        } else {
            photoView.setPeer(account: item.context.account, peer: item.effectivePeer)
        }
        

        updatePhoto(item, animated: animated)
        
        updateCollapsedPhotoVisibility()
        photoContainer.setAccessibilityLabel(strings().voiceOverCommonPhotoOf(item.effectivePeer?.displayTitle ?? TGUIKitAccessibility.spokenText(item.nameLayout.attributedString)))

        if !item.photos.isEmpty {
            
            if let first = item.photos.first, let video = first.image.videoRepresentations.last, item.updatingPhotoState == nil {
               
                let equal = videoRepresentation?.resource.id == video.resource.id
                
                if !equal {
                    
                    self.photoVideoView?.removeFromSuperview()
                    self.photoVideoView = nil
                    
                    self.photoVideoView = MediaPlayerView(backgroundThread: true)
                    if #available(macOS 10.15, *) {
                        self.photoView.layer?.cornerCurve = .circular
                    } 
                    if let photoEditableView = self.photoEditableView {
                        photoContainer.addSubview(self.photoVideoView!, positioned: .below, relativeTo: photoEditableView)
                    } else {
                        photoContainer.addSubview(self.photoVideoView!)

                    }
                    self.photoVideoView!.isEventLess = true
                    
                    self.photoVideoView!.frame = self.photoView.frame

                    
                    let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: arc4random64()), partialReference: nil, resource: video.resource, previewRepresentations: first.image.representations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: video.resource.size, attributes: [], alternativeRepresentations: [])
                    
                    
                    let reference: MediaResourceReference
                    
                    if let peer = item.peer, let peerReference = PeerReference(peer) {
                        reference = MediaResourceReference.avatar(peer: peerReference, resource: file.resource)
                    } else {
                        reference = MediaResourceReference.standalone(resource: file.resource)
                    }
                    let userLocation: MediaResourceUserLocation
                    if let id = item.peer?.id {
                        userLocation = .peer(id)
                    } else {
                        userLocation = .other
                    }
                    
                    let mediaPlayer = MediaPlayer(postbox: item.context.account.postbox, userLocation: userLocation, userContentType: .avatar, reference: reference, streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
                    
                    mediaPlayer.actionAtEnd = .loop(nil)
                    
                    self.photoVideoPlayer = mediaPlayer
                    
                    if let seekTo = video.startTimestamp {
                        mediaPlayer.seek(timestamp: seekTo)
                    }
                    mediaPlayer.attachPlayerView(self.photoVideoView!)
                    self.videoRepresentation = video
                    updatePlayerIfNeeded()
                }
                
                
            } else {
                self.photoVideoPlayer = nil
                self.photoVideoView?.removeFromSuperview()
                self.photoVideoView = nil
                self.videoRepresentation = nil
            }
        } else {
            self.photoVideoPlayer = nil
            self.photoVideoView?.removeFromSuperview()
            self.photoVideoView = nil
            self.videoRepresentation = nil
        }
        

        let uniqueContent = !item.usesProfileLayout && !item.editing && item.colorfulProfile ? item.peer?.emojiStatus.flatMap(UniqueGiftBackgroundContent.init(emojiStatus:)) : nil
        if let uniqueContent {
            if self.uniqueBackground == nil {
                let current = UniqueGiftBackgroundView(frame: backgroundView.frame)
                addSubview(current, positioned: .above, relativeTo: backgroundView)
                self.uniqueBackground = current
            }
            self.uniqueBackgroundContent = uniqueContent
        } else if let view = self.uniqueBackground {
            performSubviewRemoval(view, animated: animated)
            self.uniqueBackground = nil
            self.uniqueBackgroundContent = nil
        }

        if uniqueContent == nil, !item.editing, let emoji = item.peer?.profileBackgroundEmojiId, item.hasBackgroundGradient {
            let current: PeerInfoSpawnEmojiView
            if let view = self.emojiSpawn {
                current = view
            } else {
                var rect = focus(NSMakeSize(180, 180))
                rect.origin.y = 0
                current = PeerInfoSpawnEmojiView(frame: rect)
                self.emojiSpawn = current
                current.isEventLess = true
                addSubview(current, positioned: .above, relativeTo: backgroundView)
            }
            
            current.darkensCover = item.patternDarkensCover
            let host = profilePatternHost(for: item)
            let animateGlyphs = animated && (host == nil || current.superview === host)
            current.set(fileId: emoji, color: item.profileEmojiColor, context: item.context, animated: animateGlyphs)
        } else if let view = self.emojiSpawn {
            performSubviewRemoval(view, animated: animated)
            self.emojiSpawn = nil
        }
        
        if let musicFile = item.musicFile, !item.editing {
            let current: PeerInfoMusicView
            if let view = self.musicView {
                current = view
            } else {
                let musicHeight = PeerInfoMusicView.height(colorful: item.colorfulProfile)
                let initialFrame = item.usesProfileLayout ? .zero : NSMakeRect(0, item.height - musicHeight, frame.width, musicHeight)
                current = PeerInfoMusicView(frame: initialFrame)
                self.musicView = current
                self.addSubview(current)
            }
            let colorfullText = PeerInfoHeadItem<Context>.textColor(item.peer, threadId: item.threadId, context: item.context)
            
            let compact = item.usesProfileLayout
            let overPhoto = item.isAvatarExpanded
            let primaryColor = overPhoto ? NSColor.white : (compact || item.colorfulProfile ? colorfullText : theme.colors.accent)
            let secondaryColor = overPhoto || item.colorfulProfile ? primaryColor.withAlphaComponent(0.75) : theme.colors.grayText
            let musicY = item.profileHeaderStack.musicY + item.inset.top + PeerInfoMusicView.height(colorful: true) / 2
            let fill = compact && item.colorfulProfile ? backgroundView.profileGradientColor(at: musicY).withAlphaComponent(0.55) : theme.colors.background
            current.update(file: musicFile, primaryText: primaryColor, secondaryText: secondaryColor, backgroundColor: fill, colorfull: item.colorfulProfile, compact: compact, overPhoto: overPhoto)
                        
            current.control.setSingle(handler: { [weak item] _ in
                item?.openProfileMusic()
            }, for: .Click)
            
        } else if let view = self.musicView {
            performSubviewRemoval(view, animated: animated)
            self.musicView = nil
        }

        if let walletBalance = item.walletBalance, !item.editing {
            if #available(macOS 10.15, *), let card = (item.peerView.cachedData as? CachedUserData)?.walletCard, card != self.preloadedWalletCard {
                self.preloadedWalletCard = card
                PeerInfoUIHooks.shared.walletHooks.preloadPeerCard(item.context, card)
            }
            let current: PeerInfoBalanceView
            if let view = self.balanceView {
                current = view
            } else {
                current = PeerInfoBalanceView(frame: .zero)
                self.balanceView = current
                self.addSubview(current)
                if animated {
                    current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            }
            let overPhoto = item.isAvatarExpanded
            let textColor = overPhoto ? NSColor.white : item.textColor
            let iconColor = overPhoto || item.colorfulProfile ? textColor : theme.colors.accent
            let balanceY = item.profileHeaderStack.balanceY + item.inset.top + PeerInfoBalanceView.height / 2
            let fill = item.colorfulProfile ? backgroundView.profileGradientColor(at: balanceY).withAlphaComponent(0.55) : theme.colors.background
            current.update(balance: walletBalance, textColor: textColor, iconColor: iconColor, backgroundColor: fill,
                           colorfull: item.colorfulProfile || overPhoto, useGlass: item.usesProfileLayout, overPhoto: overPhoto)

            current.control.setSingle(handler: { [weak item, weak current] _ in
                item?.openWalletBalance(morphSource: { [weak current] in current?.control })
            }, for: .Click)
        } else if let view = self.balanceView {
            performSubviewRemoval(view, animated: animated)
            self.balanceView = nil
        }
        
        if  item.hasLiveStream {
            let current: ImageView
            if let view = liveStreamView {
                current = view
            } else {
                current = ImageView()
                current.setAccessibilityLabel(strings().voiceOverCommonLive)
                self.liveStreamView = current
                photoContainer.addSubview(current)
            }
            current.image = generateLiveStreamBadge(fontSize: .small, outerColor: theme.colors.background)
            current.sizeToFit()
        } else if let view = liveStreamView {
            performSubviewRemoval(view, animated: animated)
            self.liveStreamView = nil
        }
        
        self.updateSpawnerFraction()
        
        self.photoVideoView?.layer?.cornerRadius = collapsedPhotoCornerRadius(item)
        
        updateExpandedPhoto(item, animated: animated)

        inlineIdentity.isHidden = item.canPinProfileIdentity && item.table?.superview is PeerInfoView<Context>
        if !inlineIdentity.isHidden {
            inlineIdentity.update(item, animated: animated)
            inlineIdentity.change(opacity: item.editing ? 0 : 1, animated: animated)
        }
        runGiftStatusIntroIfNeeded(item)

        backgroundView.change(opacity: !item.usesProfileLayout && !item.editing && item.colorfulProfile && uniqueBackground == nil ? 1 : 0, animated: animated)

        layoutActionItems(item.items, animated: animated)
        
        
        photoContainer.userInteractionEnabled = !item.editing
        
        
        if item.canEditPhoto || self.activeDragging || item.updatingPhotoState != nil {
            if photoEditableView == nil {
                photoEditableView = .init(frame: NSMakeRect(0, 0, item.photoDimension, item.photoDimension))
                photoContainer.addSubview(photoEditableView!)
                if animated {
                    photoEditableView?.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            }
            photoEditableView?.layer?.cornerRadius = item.isForum ? item.photoDimension / 3 : item.photoDimension / 2
            
            photoEditableView?.updateState(item.updatingPhotoState, animated: animated)
            photoEditableView?.setup = item.updatePhoto
        } else {
            if let photoEditableView = self.photoEditableView {
                self.photoEditableView = nil
                if animated {
                    photoEditableView.layer?.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak photoEditableView] _ in
                        photoEditableView?.removeFromSuperview()
                    })
                } else {
                    photoEditableView.removeFromSuperview()
                }
            }
        }
        
        
        
        photoContainer.scaleOnClick = !item.isAvatarExpanded
        
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        if let avatarStoryComponent = item.avatarStoryComponent {
            photoView.update(component: avatarStoryComponent, availableSize: NSMakeSize(item.photoDimension - 6, item.photoDimension - 6), transition: transition)
            self.photoVideoView?._change(size: NSMakeSize(item.photoDimension - 6, item.photoDimension - 6), animated: animated)
            self.photoVideoView?._change(pos: NSMakePoint(3, 3), animated: animated)
        } else  {
            photoView.update(component: nil, availableSize: NSMakeSize(item.photoDimension, item.photoDimension), transition: transition)
            self.photoVideoView?._change(size: NSMakeSize(item.photoDimension, item.photoDimension), animated: animated)
            self.photoVideoView?._change(pos: NSMakePoint(0, 0), animated: animated)
        }
        

        self.updateLayout(size: NSMakeSize(frame.width, item.height), transition: transition)
        
        updateListeners()
        
    }
    
    
    
    override func interactionContentView(for innerId: AnyHashable, animateIn: Bool ) -> NSView {
        if let expandedPhotoView {
            if animateIn {
                overlayRestoreToken += 1
                let token = overlayRestoreToken
                setExpandedOverlaysVisible(false, animated: false)
                delay(0.6) { [weak self] in
                    guard let self, self.overlayRestoreToken == token else {
                        return
                    }
                    self.setExpandedOverlaysVisible(true, animated: true)
                }
            }
            return expandedPhotoView
        }
        return photoView.avatar
    }

    private var overlayRestoreToken = 0

    override func interactionControllerDidFinishAnimation(interactive: Bool, innerId: AnyHashable) {
        overlayRestoreToken += 1
        setExpandedOverlaysVisible(true, animated: true)
    }

    private func setExpandedOverlaysVisible(_ visible: Bool, animated: Bool) {
        if visible, let item = self.item as? PeerInfoHeadItem<Context>, item.editing {
            return
        }
        let views: [View?] = [inlineIdentity, musicView, actionsView, balanceView]
        for view in views.compactMap({ $0 }) where view.layer?.opacity != (visible ? 1 : 0) {
            view.change(opacity: visible ? 1 : 0, animated: animated)
        }
    }
    
    override func copy() -> Any {
        if let expandedPhotoView {
            return expandedPhotoView.copy()
        }
        return photoView.copy()
    }
    
    private var inlineTopicPhotoLayer: InlineStickerItemLayer?
    private var topicPhotoView: Control?

    private func updatePhoto(_ item: PeerInfoHeadItem<Context>, animated: Bool) {
        let context = item.context
        
        if let threadData = item.threadData, item.isForum {
            let size = NSMakeSize(item.photoDimension, item.photoDimension)
            let topicView: Control
            if let view = self.topicPhotoView {
                topicView = view
            } else {
                topicView = Control(frame: size.bounds)
                topicView.scaleOnClick = true
                topicView.setAccessibilityLabel(strings().voiceOverCommonEmoji)
                self.topicPhotoView = topicView
                photoContainer.addSubview(topicView)
                
                topicView.set(handler: { [weak self] _ in
                    if let file = self?.inlineTopicPhotoLayer?.file {
                        let reference = file.emojiReference ?? file.stickerReference
                        if let reference = reference {
                            showModal(with: StickerPackPreviewModalController(context, peerId: nil, references: [.emoji(reference)]), for: context.window)
                        }
                    }
                }, for: .Click)
            }
                        
            let current: InlineStickerItemLayer
            if let layer = self.inlineTopicPhotoLayer, layer.file?.fileId.id == threadData.info.icon {
                current = layer
            } else {
                if let layer = inlineTopicPhotoLayer {
                    performSublayerRemoval(layer, animated: animated)
                    self.inlineTopicPhotoLayer = nil
                }
                let info = threadData.info
                if let fileId = info.icon {
                    current = .init(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: .loop)
                } else {
                    let file = ForumUI.makeIconFile(title: info.title, iconColor: info.iconColor, isGeneral: item.threadId == 1)
                    current = .init(account: context.account, file: file, size: size, playPolicy: .loop)
                }
                current.superview = topicView
                topicView.layer?.addSublayer(current)
                self.inlineTopicPhotoLayer = current
            }
        } else {
            if let layer = inlineTopicPhotoLayer {
                performSublayerRemoval(layer, animated: animated)
                self.inlineTopicPhotoLayer = nil
            }
            if let view = self.topicPhotoView {
                performSubviewRemoval(view, animated: animated)
                self.topicPhotoView = nil
            }
        }
        self.updateAnimatableContent()
    }
    



    override func updateAnimatableContent() -> Void {
        let checkValue:(InlineStickerItemLayer)->Void = { value in
            if let superview = value.superview {
                var isKeyWindow: Bool = false
                if let window = superview.window {
                    if !window.canBecomeKey {
                        isKeyWindow = true
                    } else {
                        isKeyWindow = window.isKeyWindow
                    }
                }
                value.isPlayable = superview.visibleRect != .zero && isKeyWindow
            }
        }
        if let value = inlineTopicPhotoLayer {
            checkValue(value)
        }
    }
    
    func takeControl() -> NSView? {
        return self.photoView
    }
    func setOpenProgress(_ signal:Signal<Never, NoError>) {
        SetOpenStoryDisposable(self.photoView.pushLoadingStatus(signal: signal))
    }
    
}
