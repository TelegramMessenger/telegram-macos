import Cocoa
import HostedRows
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import DateUtils
import FoundationUtils
import MessageUtils
import TelegramContext
import TelegramUtils
import TelegramTheme
import TelegramMediaUtils
import Localization
import Strings
import AvatarUI
import ChatUI

private func getGroupPeers(_ group:[ChannelAdminEventLogEntry]) -> [Peer] {
    var groupPeers:[Peer] = []
    for item in group {
        switch item.event.action {
        case let.deleteMessage(message):
            if let author = message.author {
                let contains = groupPeers.contains(where: { $0.id == author.id })
                if !contains {
                    groupPeers.append(author)
                }
            }
            default:
                break
        }
    }
    return groupPeers
}

private var banHelp:[TelegramChatBannedRightsFlags] {
    var order:[TelegramChatBannedRightsFlags] = []
    order.append(.banSendText)
    order.append(.banReadMessages)
    order.append(.banChangeInfo)
    order.append(.banSendMedia)
    order.append(.banSendStickers)
    order.append(.banSendGifs)
    order.append(.banAddMembers)
    order.append(.banPinMessages)
    order.append(.banSendInline)
    order.append(.banSendPolls)
    order.append(.banEmbedLinks)
    order.append(.banEditRank)
    return order
}

func rightsHelp(_ peer: Peer) -> (specific: TelegramChatAdminRightsFlags, order: [TelegramChatAdminRightsFlags]) {
    let maskRightsFlags: TelegramChatAdminRightsFlags
    let rightsOrder: [TelegramChatAdminRightsFlags]
    
    if peer.isGroup || peer.isSupergroup || peer.isGigagroup {
        maskRightsFlags = .peerSpecific(peer: .init(peer))
        rightsOrder = [
            .canChangeInfo,
            .canPostMessages,
            .canManageDirect,
            .canEditMessages,
            .canDeleteMessages,
            .canAddAdmins,
            .canBeAnonymous,
        ]
    } else {
        maskRightsFlags = .peerSpecific(peer: .init(peer))
        rightsOrder = [
            .canChangeInfo,
            .canDeleteMessages,
            .canBanUsers,
            .canInviteUsers,
            .canPinMessages,
            .canManageTopics,
            .canManageCalls,
            .canAddAdmins,
            .canBeAnonymous
            
        ]
    }
    return (specific: maskRightsFlags, order: rightsOrder)
}

private struct ServiceEventLogMessagePanel {
    let header:ChannelEventLogCaption
    let content:ChannelEventLogCaption
    
    var height: CGFloat {
        return header.layoutSize.height + content.layoutSize.height + 2
    }
}

private let defaultContentInset: NSEdgeInsets = NSEdgeInsets(left: 20, right: 20, top: 6, bottom: 6)

private class ServiceEventLogMessageContentItem {
    let peer:Peer
    let chatInteraction:ChatInteraction
    let name:ChannelEventLogCaption
    let date:ChannelEventLogCaption
    let content:ChannelEventLogCaption
    let panel:ServiceEventLogMessagePanel?
    private var _width:CGFloat = 0
    init(peer:Peer, chatInteraction:ChatInteraction, name: ChannelEventLogCaption, date: ChannelEventLogCaption, content: ChannelEventLogCaption, panel: ServiceEventLogMessagePanel? = nil) {
        self.peer = peer
        self.name = name
        self.date = date
        self.content = content
        self.panel = panel
        self.chatInteraction = chatInteraction
    }
    func measure(_ width: CGFloat) {
        _width = width
        let contentInset:CGFloat = 36 + 10
        name.measure(width: width - contentInset)
        date.measure(width: .greatestFiniteMagnitude)
        content.measure(width: width - contentInset - date.layoutSize.width)
        panel?.header.measure(width: width - contentInset - date.layoutSize.width)
        panel?.content.measure(width: width - contentInset - date.layoutSize.width)
    }
    
    var contentSize: NSSize {
        return NSMakeSize(_width - date.layoutSize.width, content.layoutSize.height)
    }
    var panelSize: NSSize {
        if let panel = panel {
            return NSMakeSize(_width, panel.height)
        }
        return NSZeroSize
    }
    
    var height: CGFloat {
        var height:CGFloat = 0
        height += name.layoutSize.height
        height += 2
        height += content.layoutSize.height
        if let panel = panel {
            height += defaultContentInset.top
            height += panel.header.layoutSize.height + 2
            height += panel.content.layoutSize.height
        }
        
        return (max(36, height))
    }
}


private class ServiceEventLogMessagePanelView : View {
    private let headerView = ChannelEventLogCaptionView()
    private let textView = ChannelEventLogCaptionView()
    weak var serviceItem: ServiceEventLogItem? {
        didSet {
            headerView.moderationItems = { [weak self] in self?.serviceItem?.moderationMenuItems() ?? [] }
            textView.moderationItems = headerView.moderationItems
        }
    }
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(headerView)
        addSubview(textView)
    }
    override func draw(_ layer: CALayer, in ctx: CGContext) {
        super.draw(layer, in: ctx)
        ctx.setFillColor(theme.colors.accent.cgColor)
        let radius:CGFloat = 1.0
        ctx.fill(NSMakeRect(0, radius, 2, layer.bounds.height - radius * 2))
        ctx.fillEllipse(in: CGRect(origin: CGPoint(), size: CGSize(width: radius + radius, height: radius + radius)))
        ctx.fillEllipse(in: CGRect(origin: CGPoint(x: 0.0, y: layer.bounds.height - radius * 2), size: CGSize(width: radius + radius, height: radius + radius)))
    }
    
    override func layout() {
        super.layout()
        headerView.refreshCaption()
        headerView.setFrameOrigin(NSMakePoint(8, 0))
        textView.refreshCaption()
        textView.setFrameOrigin(NSMakePoint(8, headerView.frame.maxY + 2))
    }
    
    func update(with panel: ServiceEventLogMessagePanel) {
        headerView.setCaption(panel.header)
        textView.setCaption(panel.content)
        
    }
    
    func updateColors(_ color: NSColor) {
        backgroundColor = color
        headerView.backgroundColor = color
        textView.backgroundColor = color
        needsDisplay = true
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private class ServiceEventLogMessageContainerView : View {
    fileprivate let avatar: AvatarControl = AvatarControl(font: .avatar(.short))
    fileprivate let name = ChannelEventLogCaptionView()
    fileprivate let date = ChannelEventLogCaptionView()
    fileprivate let container:View = View()
    fileprivate let messageContent = ChannelEventLogCaptionView(selectable: true)
    weak var serviceItem: ServiceEventLogItem? {
        didSet {
            name.moderationItems = { [weak self] in self?.serviceItem?.moderationMenuItems() ?? [] }
            date.moderationItems = name.moderationItems
            messageContent.moderationItems = name.moderationItems
            panelView?.serviceItem = serviceItem
        }
    }
    fileprivate var contentItem:ServiceEventLogMessageContentItem?
    fileprivate var panelView: ServiceEventLogMessagePanelView?
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        avatar.setFrameSize(36, 36)
        addSubview(avatar)
        addSubview(name)
        addSubview(date)
        addSubview(container)
        
        container.addSubview(messageContent)
    }
    
    func update(with content: ServiceEventLogMessageContentItem, account:Account) {
        self.contentItem = content
        name.setCaption(content.name)
        date.setCaption(content.date)
        avatar.setPeer(account: account, peer: content.peer)
        
        avatar.set(handler: { _ in
            content.chatInteraction.openInfo(content.peer.id, false, nil, nil)
        }, for: .Click)
        
        container.setFrameSize(content.contentSize)
        messageContent.setCaption(content.content)
        
        if let panel = content.panel {
            panelView = ServiceEventLogMessagePanelView(frame: NSZeroRect)
            panelView?.serviceItem = serviceItem
            panelView?.setFrameSize(content.panelSize)
            panelView?.update(with: panel)
            addSubview(panelView!)
        } else {
            panelView?.removeFromSuperview()
            panelView = nil
        }
        
        needsLayout = true
    }
    
    func updateColors(_ color: NSColor) {
        backgroundColor = color
        container.backgroundColor = color
        name.backgroundColor = color
        date.backgroundColor = color
        messageContent.backgroundColor = color
        panelView?.updateColors(color)
        
    }
    
    override func layout() {
        super.layout()
        if let contentItem {
            name.refreshCaption()
            date.refreshCaption()
            messageContent.refreshCaption()
            container.setFrameSize(contentItem.contentSize)
            panelView?.setFrameSize(contentItem.panelSize)
        }
        name.setFrameOrigin(NSMakePoint(avatar.frame.maxX + 10, 0))
        date.setFrameOrigin(NSMakePoint(frame.width - date.frame.width, 0))
        container.setFrameOrigin(avatar.frame.maxX + 10, name.frame.maxY + 2)
        panelView?.setFrameOrigin(avatar.frame.maxX + 10, container.frame.maxY + 6)
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
}

class ServiceEventLogItem: HostedRowItem {
    
    fileprivate let textLayout:ChannelEventLogCaption
    fileprivate var imageArguments:TransformImageArguments?
    fileprivate var image:TelegramMediaImage?
    
    override var height: CGFloat {
        var height = textLayout.layoutSize.height + (defaultContentInset.top + defaultContentInset.bottom)
        
        if let contentMessageItem = contentMessageItem {
            height += contentMessageItem.height
            if textLayout.layoutSize.height > 0 {
                height += defaultContentInset.bottom
            }
        }
        if let _ = image {
            height += 70 + defaultContentInset.top
        }
        return height
    }
    
    override func viewClass() -> AnyClass {
        return ServiceEventLogRowView.self
    }

    override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(textLayout.source)
    }
    
    
    fileprivate private(set) var contentMessageItem: ServiceEventLogMessageContentItem?
    
    fileprivate let entry: ChannelAdminEventLogEntry
    fileprivate let chatInteraction: ChatInteraction
    fileprivate let isGroup: Bool
    fileprivate let peerId: PeerId
    fileprivate let group: [ChannelAdminEventLogEntry]
    fileprivate let groupRevealed: Bool
    private let toggleGroup: () -> Void
    init(_ initialSize: NSSize, entry: ChannelAdminEventLogEntry, isGroup: Bool, chatInteraction: ChatInteraction, group:[ChannelAdminEventLogEntry] = [], groupRevealed: Bool = false, toggleGroup:@escaping()->Void) {
        self.entry = entry
        self.isGroup = isGroup
        self.group = group
        self.groupRevealed = groupRevealed
        self.toggleGroup = toggleGroup
        self.peerId = chatInteraction.peerId
        self.chatInteraction = chatInteraction
        let attributedString = NSMutableAttributedString()
        
        if let peer = entry.peers[entry.event.peerId] {
            
            let contentName = NSMutableAttributedString()
            let date:NSAttributedString = .initialize(string: DateUtils.string(forMessageListDate: entry.event.date), color: theme.colors.grayText, font: .normal(.short))
            var nameColor:NSColor
            
            if chatInteraction.interactionContext.peerId == peer.id {
                nameColor = theme.colors.link
            } else {
                let value = abs(Int(peer.id.id._internalGetInt64Value()) % 7)
                nameColor = theme.chat.peerName(value)
            }
            
            let range = contentName.append(string: peer.displayTitle, color: nameColor, font: .medium(.text))
            contentName.add(link: ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo), for: range, color: nameColor)
            
            
            struct ChangedInfo {
                let prev:String
                let new:String
                let panelText:String?
            }
            
            struct ServiceTextInfo {
                let text:String
                let firstLink:(range:String, link: Any)
                let secondLink:(range:String, link: Any)?
            }
            
            var changedInfo:ChangedInfo? = nil
            let markdownValues = MarkdownTemplateValues()
            var serviceInfo: ServiceTextInfo?
            let peerLink = (range: peer.displayTitle, link: ChatHistoryLink.peerInfo(link: "", peerId:peer.id, action:nil, openChat: false, postId: nil, callback: chatInteraction.openInfo))
            
            switch entry.event.action {
            case let .changeTitle(prev, new):
                changedInfo = ChangedInfo(prev: prev, new: new, panelText: !prev.isEmpty ? L.eventLog.servicePreviousTitle : nil)
                serviceInfo = ServiceTextInfo(text: !isGroup ? L.channel.eventLogServiceTitleUpdated(markdownValues.insert(peer.displayTitle)) : L.group.eventLogServiceTitleUpdated(markdownValues.insert(peer.displayTitle)), firstLink: peerLink, secondLink: nil)
                
            case let .changeAbout(prev, new):
                
                let text:String
                if !new.isEmpty {
                    text = !isGroup ? L.channel.eventLogServiceAboutUpdated(markdownValues.insert(peer.displayTitle)) : L.group.eventLogServiceAboutUpdated(markdownValues.insert(peer.displayTitle))
                } else {
                    text = !isGroup ? L.channel.eventLogServiceAboutRemoved(markdownValues.insert(peer.displayTitle)) : L.group.eventLogServiceAboutRemoved(markdownValues.insert(peer.displayTitle))
                }
                
                changedInfo = ChangedInfo(prev: prev, new: new, panelText: !prev.isEmpty ? L.eventLog.servicePreviousDesc : nil)
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)

            case let .changeUsername(prev, new):
                
                let text:String
                if !new.isEmpty {
                    text = !isGroup ? L.channel.eventLogServiceLinkUpdated(markdownValues.insert(peer.displayTitle)) : L.group.eventLogServiceLinkUpdated(markdownValues.insert(peer.displayTitle))
                } else {
                    text = !isGroup ? L.channel.eventLogServiceLinkRemoved(markdownValues.insert(peer.displayTitle)) : L.group.eventLogServiceLinkRemoved(markdownValues.insert(peer.displayTitle))
                }
                
                changedInfo = ChangedInfo(prev: chatInteraction.interactionContext.meUrlPrefix + "\(prev)", new: new.isEmpty ? "" : chatInteraction.interactionContext.meUrlPrefix + "\(new)", panelText: !prev.isEmpty ? L.eventLog.servicePreviousLink : nil)
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .changeStickerPack(_, new):
                let text:String
                if let _ = new {
                    text = L.eventLog.serviceChangedStickerSet(markdownValues.insert(peer.displayTitle))
                } else {
                    text = L.eventLog.serviceRemovedStickerSet(markdownValues.insert(peer.displayTitle))
                }
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .linkedPeerUpdated(previous, updated):
                let text: String
                var secondaryLink:(range: String, link: Any)?
                if let updated = updated {
                    if isGroup {
                        text = L.channel.eventLogMessageChangedLinkedChannel(markdownValues.insert(peer.displayTitle), markdownValues.insert(updated.displayTitle))
                        secondaryLink = (range: updated.displayTitle, link: ChatHistoryLink.peerInfo(link: "", peerId: updated.id, action:nil, openChat: true, postId: nil, callback: chatInteraction.openInfo))
                    } else {
                        text = L.channel.eventLogMessageChangedLinkedGroup(markdownValues.insert(peer.displayTitle), markdownValues.insert(updated.displayTitle))
                        secondaryLink = (range: updated.displayTitle, link: ChatHistoryLink.peerInfo(link: "", peerId: updated.id, action:nil, openChat: true, postId: nil, callback: chatInteraction.openInfo))
                    }
                } else if let previous = previous {
                    if isGroup {
                        text = L.channel.eventLogMessageChangedUnlinkedChannel(markdownValues.insert(peer.displayTitle), markdownValues.insert(previous.displayTitle))
                        secondaryLink = (range: previous.displayTitle, link: ChatHistoryLink.peerInfo(link: "", peerId: previous.id, action:nil, openChat: true, postId: nil, callback: chatInteraction.openInfo))

                    } else {
                        text = L.channel.eventLogMessageChangedUnlinkedGroup(markdownValues.insert(peer.displayTitle))
                    }
                } else {
                    text = ""
                }
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: secondaryLink)
            case let .participantToggleAdmin(prev, new):
                switch prev.participant {
                case let .member(memberId, _, adminInfo: prevAdminInfo, banInfo: _, rank: prevRank, _):
                    switch new.participant {
                    case let .member(_, _, adminInfo: newAdminInfo, banInfo: _, rank: newRank, _):
                        if let memberPeer = entry.peers[memberId] {
                            let message = NSMutableAttributedString()
                   
                            var addedRights = newAdminInfo?.rights.rights ?? []
                            var removedRights:TelegramChatAdminRightsFlags = []
                            if let prevAdminInfo = prevAdminInfo {
                                addedRights = addedRights.subtracting(prevAdminInfo.rights.rights)
                                removedRights = prevAdminInfo.rights.rights.subtracting(newAdminInfo?.rights.rights ?? [])
                            }
                            
                            var justRankUpdated: Bool = false
                            
                            if prevRank != newRank {
                                let rank = newRank ?? L.chat.adminBadge
                                if removedRights.isEmpty && addedRights.isEmpty {
                                    _ = message.append(string: L.channel.eventLogMessageRankName(memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "", rank), color: theme.colors.text)
                                    justRankUpdated = true
                                }
                            }
                            if !justRankUpdated {
                                _ = message.append(string: prevAdminInfo != nil ? L.eventLog.servicePromotedChanged1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "") : L.eventLog.servicePromoted1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : ""), color: theme.colors.text)
                                
                                
                                for right in rightsHelp(peer).order {
                                    if addedRights.contains(right) {
                                        _ = message.append(string: "\n+ \(right.localizedString)", color: theme.colors.text)
                                    }
                                }
                                if !removedRights.isEmpty {
                                    for right in rightsHelp(peer).order {
                                        if removedRights.contains(right) {
                                            _ = message.append(string: "\n- \(right.localizedString)", color: theme.colors.text)
                                        }
                                    }
                                }
                                
                                if prevRank != newRank {
                                    if let rank = newRank, !rank.isEmpty {
                                        _ = message.append(string: "\n" + L.channel.eventLogServicePlusTitle(rank), color: theme.colors.text)
                                    } else {
                                        _ = message.append(string: "\n" + L.channel.eventLogServiceMinusTitle, color: theme.colors.text)
                                    }
                                }
                            }
                        
                            
                            message.addAttribute(NSAttributedString.Key.font, value: NSFont.italic(.text), range: message.range)
                            ChatHistoryLink.detectLinks(message, type: [.Mentions, .Hashtags], context: chatInteraction.interactionContext, color: theme.colors.link, openInfo: chatInteraction.openInfo, hashtag: nil, command: nil)
                            
                            message.add(link: ChatHistoryLink.peerInfo(link: "", peerId: memberId, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo), for: message.string.nsstring.range(of: memberPeer.displayTitle))
                            self.contentMessageItem = ServiceEventLogMessageContentItem(peer: peer, chatInteraction: chatInteraction, name: ChannelEventLogCaption(contentName, lineLimit: 1), date: ChannelEventLogCaption(date), content: ChannelEventLogCaption(message))
                            
                        }
                    case let .creator(memberId, _, _):
                        if let memberPeer = entry.peers[memberId] {
                            let message = NSMutableAttributedString()
                            
                            
                            _ = message.append(string: L.channel.eventLogMessageTransferedName1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : ""), color: theme.colors.text)
                            
                            
                            
                            message.addAttribute(NSAttributedString.Key.font, value: NSFont.italic(.text), range: message.range)
                            ChatHistoryLink.detectLinks(message, type: [.Mentions, .Hashtags], context: chatInteraction.interactionContext, color: theme.colors.link, openInfo: chatInteraction.openInfo, hashtag: nil, command: nil)
                            
                            message.add(link: ChatHistoryLink.peerInfo(link: "", peerId: memberId, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo), for: message.string.nsstring.range(of: memberPeer.displayTitle))
                            self.contentMessageItem = ServiceEventLogMessageContentItem(peer: peer, chatInteraction: chatInteraction, name: ChannelEventLogCaption(contentName, lineLimit: 1), date: ChannelEventLogCaption(date), content: ChannelEventLogCaption(message))
                            
                        }
                    }
                case let .creator(memberId, prevAdminInfo, prevRank):
                    switch new.participant {
                    case .creator(memberId, let newAdminInfo, let newRank):
                        if let memberPeer = entry.peers[memberId] {
                            let message = NSMutableAttributedString()
                            
                            var addedRights = newAdminInfo?.rights.rights ?? []
                            var removedRights:TelegramChatAdminRightsFlags = []
                            if let prevAdminInfo = prevAdminInfo {
                                addedRights = addedRights.subtracting(prevAdminInfo.rights.rights)
                                removedRights = prevAdminInfo.rights.rights.subtracting(newAdminInfo?.rights.rights ?? [])
                            }
                            
                            var justRankUpdated: Bool = false
                            
                            if prevRank != newRank {
                                let rank = newRank ?? L.chat.adminBadge
                                if removedRights.isEmpty && addedRights.isEmpty {
                                    _ = message.append(string: L.channel.eventLogMessageRankName(memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "", rank), color: theme.colors.text)
                                    justRankUpdated = true
                                }
                            }
                            if !justRankUpdated {
                                _ = message.append(string: prevAdminInfo != nil ? L.eventLog.servicePromotedChanged1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "") : L.eventLog.servicePromoted1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : ""), color: theme.colors.text)
                                
                                
                                for right in rightsHelp(peer).order {
                                    if addedRights.contains(right) {
                                        _ = message.append(string: "\n+ \(right.localizedString)", color: theme.colors.text)
                                    }
                                }
                                if !removedRights.isEmpty {
                                    for right in rightsHelp(peer).order {
                                        if removedRights.contains(right) {
                                            _ = message.append(string: "\n- \(right.localizedString)", color: theme.colors.text)
                                        }
                                    }
                                }
                                
                                if prevRank != newRank {
                                    if let rank = newRank, !rank.isEmpty {
                                        _ = message.append(string: "\n" + L.channel.eventLogServicePlusTitle(rank), color: theme.colors.text)
                                    } else {
                                        _ = message.append(string: "\n" + L.channel.eventLogServiceMinusTitle, color: theme.colors.text)
                                    }
                                }
                            }
                            
                            
                            message.addAttribute(NSAttributedString.Key.font, value: NSFont.italic(.text), range: message.range)
                            ChatHistoryLink.detectLinks(message, type: [.Mentions, .Hashtags], context: chatInteraction.interactionContext, color: theme.colors.link, openInfo: chatInteraction.openInfo, hashtag: nil, command: nil)
                            
                            message.add(link: ChatHistoryLink.peerInfo(link: "", peerId: memberId, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo), for: message.string.nsstring.range(of: memberPeer.displayTitle))
                            self.contentMessageItem = ServiceEventLogMessageContentItem(peer: peer, chatInteraction: chatInteraction, name: ChannelEventLogCaption(contentName, lineLimit: 1), date: ChannelEventLogCaption(date), content: ChannelEventLogCaption(message))
                            
                        }
                    default:
                        break
                    }
                }
            case .deleteMessage:
                let text: String
                let groupPeers: [Peer] = getGroupPeers(group)
                
                let names: String
                if groupPeers.count == 1 {
                    names = groupPeers[0].compactDisplayTitle
                } else if groupPeers.count == 2 {
                    names = L.eventLog.serviceAnd(groupPeers[0].compactDisplayTitle, groupPeers[1].compactDisplayTitle)
                } else {
                    let sub = groupPeers.prefix(groupPeers.count - 1).map { $0.compactDisplayTitle }.joined(separator: ", ")
                    names = L.eventLog.serviceAnd(sub, groupPeers[groupPeers.count - 1].compactDisplayTitle)
                }
                
                if group.count > 1 {
                    if groupRevealed {
                        text = L.eventLog.serviceDeletedMessageMultipleHide(markdownValues.insert(peer.displayTitle), group.count, markdownValues.insert(names))
                    } else {
                        text = L.eventLog.serviceDeletedMessageMultipleShow(markdownValues.insert(peer.displayTitle), group.count, markdownValues.insert(names))
                    }
                } else {
                    text = L.eventLog.serviceDeletedMessage(markdownValues.insert(peer.displayTitle))
                }
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .editMessage(prev, new):
                if new.anyMedia is TelegramMediaImage || new.anyMedia is TelegramMediaFile {
                    if prev.media.isEmpty {
                        serviceInfo = ServiceTextInfo(text: L.eventLog.serviceAddedMedia(markdownValues.insert(peer.displayTitle)), firstLink: peerLink, secondLink: nil)
                    } else {
                        if !new.media[0].isSemanticallyEqual(to: prev.media[0]) {
                            serviceInfo = ServiceTextInfo(text: L.eventLog.serviceEditedMedia(markdownValues.insert(peer.displayTitle)), firstLink: peerLink, secondLink: nil)
                        } else {
                            serviceInfo = ServiceTextInfo(text: L.eventLog.serviceEditedCaption(markdownValues.insert(peer.displayTitle)), firstLink: peerLink, secondLink: nil)
                        }
                    }
                   
                } else if let media = new.anyMedia as? TelegramMediaAction {
                    switch media.action {
                    case let .groupPhoneCall(_, _, _, duration):
                        if let duration = duration {
                            let text: String
                            if new.author?.id == chatInteraction.interactionContext.peerId {
                                text = L.chat.serviceVoiceChatFinishedYou(autoremoveLocalized(Int(duration)))
                            } else {
                                text = L.chat.serviceVoiceChatFinished(markdownValues.insert(peer.displayTitle), autoremoveLocalized(Int(duration)))
                            }
                            serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
                        }
                    default:
                        serviceInfo = ServiceTextInfo(text: L.eventLog.serviceEditedMessage(markdownValues.insert(peer.displayTitle)), firstLink: peerLink, secondLink: nil)
                    }
                } else {
                    serviceInfo = ServiceTextInfo(text: L.eventLog.serviceEditedMessage(markdownValues.insert(peer.displayTitle)), firstLink: peerLink, secondLink: nil)
                }
            case let .sendMessage(new):
                if let media = new.extendedMedia as? TelegramMediaAction {
                    switch media.action {
                    case let .groupPhoneCall(_, _, _, duration):
                        if let duration = duration {
                            let text: String
                            if new.author?.id == chatInteraction.interactionContext.peerId {
                                text = L.chat.serviceVoiceChatFinishedYou(autoremoveLocalized(Int(duration)))
                            } else {
                                text = L.chat.serviceVoiceChatFinished(markdownValues.insert(peer.displayTitle), autoremoveLocalized(Int(duration)))
                            }
                            serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
                        }
                    default:
                        serviceInfo = ServiceTextInfo(text: L.eventLog.servicePostMessage(markdownValues.insert(peer.displayTitle)), firstLink: peerLink, secondLink: nil)
                    }
                } else {
                    serviceInfo = ServiceTextInfo(text: L.eventLog.servicePostMessage(markdownValues.insert(peer.displayTitle)), firstLink: peerLink, secondLink: nil)
                }
            case let .participantToggleBan(prev, new):
                switch prev.participant {
                case let .member(memberId, _, adminInfo: _, banInfo: prevBanInfo, rank: _, _):
                    switch new.participant {
                    case let .member(_, _, adminInfo: _, banInfo: newBanInfo, rank: _, _):
                        let message = NSMutableAttributedString()
                        if let memberPeer = entry.peers[memberId] {
                            
                            var addedRights = newBanInfo?.rights.flags ?? []
                            var removedRights:TelegramChatBannedRightsFlags = []
                            if let prevBanInfo = prevBanInfo {
                                addedRights = addedRights.subtracting(prevBanInfo.rights.flags)
                                removedRights = prevBanInfo.rights.flags.subtracting(newBanInfo?.rights.flags ?? [])
                            }
                            
                            let text:String
                            
                            if !addedRights.contains(.banReadMessages) {
                                
                                if let _ = prevBanInfo {
                                    if let newBanInfo = newBanInfo {
                                        text = newBanInfo.rights.untilDate != .max && newBanInfo.rights.untilDate != 0 ? L.eventLog.serviceDemotedChangedUntil1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "", newBanInfo.rights.formattedUntilDate) : L.eventLog.serviceDemotedChanged1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "")
                                    } else {
                                        text = L.eventLog.serviceDemotedChanged1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "")
                                    }
                                } else {
                                    if let newBanInfo = newBanInfo {
                                        text = newBanInfo.rights.untilDate != .max && newBanInfo.rights.untilDate != 0 ? L.eventLog.serviceDemotedUntil1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "", newBanInfo.rights.formattedUntilDate) : L.eventLog.serviceDemoted1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "")
                                    } else {
                                        text = L.eventLog.serviceDemotedChanged1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "")
                                    }
                                }
                            } else {
                                text = L.eventLog.serviceBanned1(memberPeer.displayTitle, memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "")
                            }
                            
                            _ = message.append(string: text, color: theme.colors.text)
                            
                            
                            if !addedRights.contains(.banReadMessages) {
                                for right in banHelp {
                                    if addedRights.contains(right) {
                                        _ = message.append(string: "\n- \(right.localizedString)", color: theme.colors.text)
                                    }
                                }
                                if !removedRights.isEmpty {
                                    for right in banHelp {
                                        if removedRights.contains(right) {
                                            _ = message.append(string: "\n+ \(right.localizedString)", color: theme.colors.text)
                                        }
                                    }
                                }
                            }
                            message.addAttribute(NSAttributedString.Key.font, value: NSFont.italic(.text), range: message.range)
                            ChatHistoryLink.detectLinks(message, type: [.Mentions, .Hashtags], context: chatInteraction.interactionContext, color: theme.colors.link, openInfo: chatInteraction.openInfo, hashtag: nil, command: nil)
                            
                            message.add(link: ChatHistoryLink.peerInfo(link: "", peerId: memberId, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo), for: message.string.nsstring.range(of: memberPeer.displayTitle))
                            self.contentMessageItem = ServiceEventLogMessageContentItem(peer: peer, chatInteraction: chatInteraction, name: ChannelEventLogCaption(contentName, lineLimit: 1), date: ChannelEventLogCaption(date), content: ChannelEventLogCaption(message))
                            
                        }
                    default:
                        break
                    }
                default:
                    break
                }
            case .updatePinned(let message):
                serviceInfo = ServiceTextInfo(text: message != nil ? L.eventLog.serviceUpdatePinned(markdownValues.insert(peer.displayTitle)) : L.eventLog.serviceRemovePinned(markdownValues.insert(peer.displayTitle)), firstLink: peerLink, secondLink: nil)
            case let .toggleInvites(value):
                let text:String
                if value {
                    text = L.group.eventLogServiceEnableInvites(markdownValues.insert(peer.displayTitle))
                } else {
                    text = L.group.eventLogServiceDisableInvites(markdownValues.insert(peer.displayTitle))
                }
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .toggleSignatures(value):
                let text:String
                if value {
                    text = L.channel.eventLogServiceEnableSignatures(markdownValues.insert(peer.displayTitle))
                } else {
                    text = L.channel.eventLogServiceDisableSignatures(markdownValues.insert(peer.displayTitle))
                }
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .changePhoto(_, new):
                let text:String
                if new.0.isEmpty {
                    text = isGroup ? L.group.eventLogServicePhotoRemoved(markdownValues.insert(peer.displayTitle)) : L.channel.eventLogServicePhotoRemoved(markdownValues.insert(peer.displayTitle))
                } else {
                    text = isGroup ? L.group.eventLogServicePhotoUpdated(markdownValues.insert(peer.displayTitle)) : L.channel.eventLogServicePhotoUpdated(markdownValues.insert(peer.displayTitle))
                    
                    let size = NSMakeSize(70, 70)
                    imageArguments = TransformImageArguments(corners: ImageCorners(radius: size.width / 2), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
                    image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: new.0, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                }
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case .participantLeave:
                let text:String = isGroup ? L.group.eventLogServiceUpdateLeft(markdownValues.insert(peer.displayTitle)) : L.channel.eventLogServiceUpdateLeft(markdownValues.insert(peer.displayTitle))
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case .participantJoin:
                let text:String = isGroup ? L.group.eventLogServiceUpdateJoin(markdownValues.insert(peer.displayTitle)) : L.channel.eventLogServiceUpdateJoin(markdownValues.insert(peer.displayTitle))
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .updateSlowmode(_, newValue):
                let text:String = newValue == nil || newValue == 0 ? L.channel.eventLogServiceDisabledSlowMode(markdownValues.insert(peer.displayTitle)) : L.channel.eventLogServiceSetSlowMode1(markdownValues.insert(peer.displayTitle), autoremoveLocalized(Int(newValue!)))
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .updateDefaultBannedRights(prev, new):
                let message = NSMutableAttributedString()
                _ = message.append(string: L.eventLog.serviceChangedDefaultsRights, color: theme.colors.text)
                var addedRights = new.flags
                var removedRights:TelegramChatBannedRightsFlags = []
                addedRights = addedRights.subtracting(prev.flags)
                removedRights = prev.flags.subtracting(new.flags)
                
                for right in banHelp {
                    if addedRights.contains(right) {
                        _ = message.append(string: "\n- \(right.localizedString)", color: theme.colors.text)
                    }
                }
                if !removedRights.isEmpty {
                    for right in banHelp {
                        if removedRights.contains(right) {
                            _ = message.append(string: "\n+ \(right.localizedString)", color: theme.colors.text)
                        }
                    }
                }
                
                message.addAttribute(NSAttributedString.Key.font, value: NSFont.italic(.text), range: message.range)
                self.contentMessageItem = ServiceEventLogMessageContentItem(peer: peer, chatInteraction: chatInteraction, name: ChannelEventLogCaption(contentName, lineLimit: 1), date: ChannelEventLogCaption(date), content: ChannelEventLogCaption(message))
            case .startGroupCall:
                let text = L.channel.adminLogStartedVoiceChat(markdownValues.insert(peer.displayTitle))
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case .endGroupCall:
                let text = L.channel.adminLogEndedVoiceChat(markdownValues.insert(peer.displayTitle))
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .groupCallUpdateParticipantMuteStatus(peerId, isMuted):
                if let secondary = entry.peers[peerId] {
                    let secondaryLink = (range: secondary.displayTitle, link: ChatHistoryLink.peerInfo(link: "", peerId: secondary.id, action:nil, openChat: true, postId: nil, callback: chatInteraction.openInfo))
                    let text: String
                    if isMuted {
                        text = L.channel.adminLogMutedParticipant(markdownValues.insert(peer.displayTitle), markdownValues.insert(secondary.displayTitle))
                    } else {
                        text = L.channel.adminLogUnmutedMutedParticipant(markdownValues.insert(peer.displayTitle), markdownValues.insert(secondary.displayTitle))
                    }
                    serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: secondaryLink)
                }
            case let .updateGroupCallSettings(joinMuted):
                let text: String
                if joinMuted {
                    text = L.channel.adminLogMutedNewMembers(markdownValues.insert(peer.displayTitle))
                } else {
                    text = L.channel.adminLogAllowedNewMembersToSpeak(markdownValues.insert(peer.displayTitle))
                }
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .deleteExportedInvitation(invite):
                if let inviteLink = exportedInvitationLink(invite) {
                    let text = L.channel.adminLogDeletedInviteLink(markdownValues.insert(peer.displayTitle), markdownValues.insert(inviteLink.replacingOccurrences(of: "https://", with: "")))
                    serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
                }
            case let .editExportedInvitation(_, invite):
                if let inviteLink = exportedInvitationLink(invite) {
                    let text = L.channel.adminLogEditedInviteLink(markdownValues.insert(peer.displayTitle), markdownValues.insert(inviteLink.replacingOccurrences(of: "https://", with: "")))
                    serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
                }
            case let .revokeExportedInvitation(invite):
                if let inviteLink = exportedInvitationLink(invite) {
                    let text = L.channel.adminLogRevokedInviteLink(markdownValues.insert(peer.displayTitle), markdownValues.insert(inviteLink.replacingOccurrences(of: "https://", with: "")))
                    serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
                }
            case let .participantJoinedViaInvite(invite, joinedViaFolderLink):
                if let inviteLink = exportedInvitationLink(invite) {
                    let text: String
                    if joinedViaFolderLink {
                       text = L.channel.adminLogJoinedViaInviteLinkViaFolder(markdownValues.insert(peer.displayTitle), markdownValues.insert(inviteLink.replacingOccurrences(of: "https://", with: "")))
                    } else {
                       text = L.channel.adminLogJoinedViaInviteLink(markdownValues.insert(peer.displayTitle), markdownValues.insert(inviteLink.replacingOccurrences(of: "https://", with: "")))
                    }
                    serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
                }
            case let  .participantJoinByRequest(invite, peerId):
                
                if let secondary = entry.peers[peerId], let inviteLink = exportedInvitationLink(invite) {
                    let secondaryLink = (range: secondary.displayTitle, link: ChatHistoryLink.peerInfo(link: "", peerId: secondary.id, action:nil, openChat: true, postId: nil, callback: chatInteraction.openInfo))
                    let text = L.channel.adminLogJoinedViaRequest(markdownValues.insert(peer.displayTitle), markdownValues.insert(inviteLink.replacingOccurrences(of: "https://", with: "")), markdownValues.insert(secondary.displayTitle))
                    serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: secondaryLink)
                }
            case let .changeHistoryTTL(_, updatedValue):
                let text: String
                if let updatedValue = updatedValue, updatedValue > 0 {
                    text = L.channel.adminLogMessageChangedAutoremoveTimeoutSet(markdownValues.insert(peer.displayTitle), timeIntervalString(Int(updatedValue)))
                } else {
                    text = L.channel.adminLogMessageChangedAutoremoveTimeoutRemove(markdownValues.insert(peer.displayTitle))
                }
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .changeAvailableReactions(_, updatedValue):
                var text: String = ""
                switch updatedValue {
                case .all:
                    text = L.channel.adminLogReactionsEnabled(markdownValues.insert(peer.displayTitle))
                case .limited(let array):
                    let emojiString = array.map { $0.string.fixed }.joined(separator: ", ")
                    text = L.channel.adminLogAllowedReactionsUpdated(markdownValues.insert(peer.displayTitle), markdownValues.insert(emojiString))
                case .empty:
                    text = L.channel.adminLogReactionsDisabled(markdownValues.insert(peer.displayTitle))
                }
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .createTopic(info):
                let text = L.channel.eventLogServiceTopicCreated(markdownValues.insert(peer.displayTitle), markdownValues.insert(info.title))
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .editTopic(prevInfo, newInfo):
                if prevInfo.info.title != newInfo.info.title {
                    let text = L.channel.eventLogServiceTopicEdited(markdownValues.insert(peer.displayTitle), markdownValues.insert(newInfo.info.title))
                    serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
                }
            case let .toggleAntiSpam(isEnabled):
                let text: String
                if isEnabled {
                    text = L.channel.eventLogServiceAntispamEnabled(markdownValues.insert(peer.displayTitle))
                } else {
                    text = L.channel.eventLogServiceAntispamDisabled(markdownValues.insert(peer.displayTitle))
                }
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .toggleCopyProtection(isEnabled):
                let text: String
                if isEnabled {
                    text = L.channel.eventLogMessageToggleNoForwardsOn(markdownValues.insert(peer.displayTitle))
                } else {
                    text = L.channel.eventLogMessageToggleNoForwardsOff(markdownValues.insert(peer.displayTitle))
                }
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .changeNameColor(prevColor, prevIcon, newColor, newIcon):
                let text: String
                
                if prevColor != newColor, prevIcon == newIcon {
                    text = L.channel.eventLogMessageChangedNameColorSetNew(markdownValues.insert(peer.displayTitle))
                    serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
                } else if prevIcon != newIcon, prevColor == newColor {
                    text = L.channel.eventLogMessageChangedBackgroundEmojiSetNew(markdownValues.insert(peer.displayTitle))
                    serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
                } else {
                    text = L.channel.eventLogMessageChangedNameAndBackground(markdownValues.insert(peer.displayTitle))
                    serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
                }
            case .changeWallpaper(_, _):
                let text = L.channel.eventLogMessageChangedWallpaper(markdownValues.insert(peer.displayTitle))
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .toggleForum(isForum):
                let text = isForum ? L.channel.eventLogServiceEnabledTopics(markdownValues.insert(peer.displayTitle)) : L.channel.eventLogServiceDisabledTopics(markdownValues.insert(peer.displayTitle))
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .togglePreHistoryHidden(hidden):
                let text = hidden ? L.channel.eventLogServiceMessageGroupPreHistoryHidden(markdownValues.insert(peer.displayTitle)) : L.channel.eventLogServiceMessageGroupPreHistoryVisible(markdownValues.insert(peer.displayTitle))
                serviceInfo = ServiceTextInfo(text: text, firstLink: peerLink, secondLink: nil)
            case let .editRank(peerId, _, newRank):
                if let memberPeer = entry.peers[peerId] {
                    let message = NSMutableAttributedString()
                    let rank = newRank.isEmpty ? L.chat.adminBadge : newRank
                    _ = message.append(string: L.channel.eventLogMessageRankName(memberPeer.addressName != nil ? "(@\(memberPeer.addressName!))" : "", rank), color: theme.colors.text)
                    message.addAttribute(NSAttributedString.Key.font, value: NSFont.italic(.text), range: message.range)
                    ChatHistoryLink.detectLinks(message, type: [.Mentions, .Hashtags], context: chatInteraction.interactionContext, color: theme.colors.link, openInfo: chatInteraction.openInfo, hashtag: nil, command: nil)
                    message.add(link: ChatHistoryLink.peerInfo(link: "", peerId: peerId, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo), for: message.string.nsstring.range(of: memberPeer.displayTitle))
                    self.contentMessageItem = ServiceEventLogMessageContentItem(peer: peer, chatInteraction: chatInteraction, name: ChannelEventLogCaption(contentName, lineLimit: 1), date: ChannelEventLogCaption(date), content: ChannelEventLogCaption(message))
                }
            default:
                break
            }
            if let serviceInfo = serviceInfo {
                
                let attr = markdownValues.render(serviceInfo.text, attributes: .init(body: .init(font: .normal(.text), textColor: theme.colors.grayText), bold: .init(font: .medium(.text), textColor: theme.colors.text), link: .init(font: .medium(.text), textColor: theme.colors.link), linkAttribute: { contents in
                    return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink("", { _ in
                        toggleGroup()
                    }))
                }))
                
                attributedString.append(attr)
                
                let range = attributedString.string.nsstring.range(of: serviceInfo.firstLink.range)
                attributedString.add(link: serviceInfo.firstLink.link, for: range)
                attributedString.addAttribute(NSAttributedString.Key.font, value: NSFont.medium(.text), range: range)
                if let second = serviceInfo.secondLink {
                    let range = attributedString.string.nsstring.range(of: second.range)
                    attributedString.add(link: second.link, for: range)
                    attributedString.addAttribute(NSAttributedString.Key.font, value: NSFont.medium(.text), range: range)
                }
                
            }
            
            if let changedInfo = changedInfo {
                
    
                let newContentAttributed = NSMutableAttributedString()
                _ = newContentAttributed.append(string: changedInfo.new, color: theme.colors.text, font: .normal(.text))
                ChatHistoryLink.detectLinks(newContentAttributed, type: [.Mentions, .Hashtags], context: chatInteraction.interactionContext, color: theme.colors.link, openInfo: chatInteraction.openInfo, hashtag: nil, command: nil)
                
                let prevContentAttributed = NSMutableAttributedString()
                _ = prevContentAttributed.append(string: changedInfo.prev, color: theme.colors.text, font: .normal(12.5))
                ChatHistoryLink.detectLinks(prevContentAttributed, type: [.Mentions, .Hashtags], context: chatInteraction.interactionContext, color: theme.colors.link, openInfo: chatInteraction.openInfo, hashtag: nil, command: nil)
                
                let panel:ServiceEventLogMessagePanel?
                if let _ = changedInfo.panelText {
                    panel = ServiceEventLogMessagePanel(header: ChannelEventLogCaption(.initialize(string: changedInfo.panelText, color: theme.colors.accent, font: .medium(.text)), lineLimit: 1), content: ChannelEventLogCaption(prevContentAttributed))
                } else {
                    panel = nil
                }
                self.contentMessageItem = ServiceEventLogMessageContentItem(peer: peer, chatInteraction: chatInteraction, name: ChannelEventLogCaption(contentName, lineLimit: 1), date: ChannelEventLogCaption(date), content: ChannelEventLogCaption(newContentAttributed), panel: panel)
            }
        }
        
        textLayout = ChannelEventLogCaption(attributedString, alignment: .center)
        super.init(initialSize)
    }
    
    override var stableId: AnyHashable {
        return entry.event.id
    }
    
    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let success = super.makeSize(width, oldWidth: oldWidth)
        textLayout.measure(width: width - (defaultContentInset.left + defaultContentInset.right))
        contentMessageItem?.measure(width - (defaultContentInset.left + defaultContentInset.right))
        return success
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        return .single(moderationMenuItems())
    }

    fileprivate func moderationMenuItems() -> [ContextMenuItem] {
        guard let channel = chatInteraction.peer as? TelegramChannel, !channel.isChannel, channel.hasPermission(.banMembers) else {
            return []
        }
        let context = chatInteraction.interactionContext
        var participant: ChannelParticipant?
        var targetPeers: [Peer] = []
        switch entry.event.action {
        case .deleteMessage:
            targetPeers = getGroupPeers(self.group)
        case let .participantToggleBan(_, new):
            targetPeers = [new.peer._asPeer()]
            participant = new.participant
        case let .participantToggleAdmin(_, new):
            targetPeers = [new.peer._asPeer()]
            participant = new.participant
        case let .participantInvite(invited):
            targetPeers = [invited.peer._asPeer()]
            participant = invited.participant
        case let .editMessage(_, new):
            if let author = new.author {
                targetPeers = [author]
            }
        case let .sendMessage(message):
            if let author = message.author {
                targetPeers = [author]
            }
        default:
            if let peer = entry.peers[entry.event.peerId] {
                targetPeers = [peer]
            }
        }

        targetPeers = targetPeers.filter { $0.id != context.peerId && ($0.isUser || $0.isBot) }
        let visiblePeers = Array(targetPeers.prefix(10))
        var items: [ContextMenuItem] = []
        for target in visiblePeers {
            let actions = AppActions.perform(.channelAdminParticipantModerationMenuItems, context, (channel, target, participant)) ?? []
            guard !actions.isEmpty else { continue }
            if targetPeers.count == 1 {
                items += actions
            } else {
                let item = ContextMenuItem(target.compactDisplayTitle)
                let submenu = ContextMenu()
                submenu.items = actions
                item.submenu = submenu
                items.append(item)
            }
        }
        if targetPeers.count > visiblePeers.count && !groupRevealed {
            items.append(ContextMenuItem(L.eventLog.serviceShowMore(group.count - 1), handler: toggleGroup))
        }
        return items
    }
}

extension ServiceEventLogItem {
    func compactItem(_ size: NSSize) -> ChatCompactEventLogServiceItem {
        let block = contentMessageItem.map {
            ChatCompactEventLogServiceItem.Block(peer: $0.peer, name: $0.name.compactLayout(), date: $0.date.compactLayout(), content: $0.content.compactLayout(),
                                                  panel: $0.panel.map { ($0.header.compactLayout(), $0.content.compactLayout()) })
        }
        return ChatCompactEventLogServiceItem(size, stableId: stableId, interaction: chatInteraction, text: textLayout.compactLayout(), block: block, image: image,
                                              imageArguments: imageArguments, accessibilityLabel: accessibilityLabel, menu: { self.moderationMenuItems() })
    }
}

private class ServiceEventLogRowView : HostedRowView {
    private let textView = ChannelEventLogCaptionView()
    private var imageView:TransformImageView?
    private var messageContent:ServiceEventLogMessageContainerView?
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)
    }
    
    override var backdorColor: NSColor {
        return .clear
    }
    
    override func updateColors() {
        super.updateColors()
        messageContent?.updateColors(backdorColor)
    }
    
    
    override func layout() {
        super.layout()
        textView.refreshCaption()
        textView.centerX(y: defaultContentInset.top)
        
        let contentInset: CGFloat = (textView.frame.height != 0 ? textView.frame.maxY : 0) + defaultContentInset.top

        if let item = item as? ServiceEventLogItem, let arguments = item.imageArguments {
            imageView?.set(arguments: arguments)
        }
        
        imageView?.centerX(y: contentInset)
        if let messageContent, let item = item as? ServiceEventLogItem, let content = item.contentMessageItem {
            messageContent.frame = NSMakeRect(defaultContentInset.left, contentInset, frame.width - (defaultContentInset.left + defaultContentInset.right), content.height)
            messageContent.setFrameOrigin(defaultContentInset.left, contentInset)
        }
    }
    
    
    override func set(item: HostedRowItem, animated: Bool) {
        if let item = item as? ServiceEventLogItem {
            textView.moderationItems = { [weak item] in item?.moderationMenuItems() ?? [] }
            textView.setCaption(item.textLayout)
            
            if let content = item.contentMessageItem {
                if messageContent == nil {
                    messageContent = ServiceEventLogMessageContainerView(frame: NSZeroRect)
                }
                messageContent?.serviceItem = item
                messageContent?.update(with: content, account: item.chatInteraction.interactionContext.account)
                messageContent?.setFrameSize(frame.width - (defaultContentInset.left + defaultContentInset.right), content.height)
                addSubview(messageContent!)
            } else {
                messageContent?.removeFromSuperview()
                messageContent = nil
            }
            
            if let image = item.image {
                if imageView == nil {
                    self.imageView = TransformImageView()
                    imageView?.setFrameSize(NSMakeSize(70, 70))
                    self.addSubview(imageView!)
                }
                
                imageView?.setSignal(chatMessagePhoto(account: item.chatInteraction.interactionContext.account, imageReference: ImageMediaReference.standalone(media: image), toRepresentationSize:NSMakeSize(100,100), scale: backingScaleFactor))
            } else {
                imageView?.removeFromSuperview()
                imageView = nil
            }
            
        }
        needsLayout = true
        super.set(item: item, animated: animated)
    }

    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
}

private func exportedInvitationLink(_ invite: ExportedInvitation) -> String? {
    switch invite {
    case let .link(link, _, _, _, _, _, _, _, _, _, _, _, _):
        return link
    case .publicJoinRequest:
        return nil
    }
}

