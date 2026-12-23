import InAppSettings
import LoomUI
import TelegramTheme

import Foundation
import LoomCore
import LoomTelegram
import ChatHeaderPanels
import ChatHistoryModel
import HiddenChats
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils

struct ChatHeaderFacts: LoomEncodableRecord {
    struct Channel: Encodable { var admin, creator: Bool }
    struct Topic: Encodable { var closed, owned: Bool }
    struct Call: Encodable { var participants: Int?; var joined, scheduled: Bool }
    struct Pin: Encodable { var dismissed, restricted: Bool }
    struct Status: Encodable {
        static let names: KeyValuePairs<PeerStatusSettings.Flags, String> = [.canReport: "report", .canBlock: "block", .canAddContact: "add", .canShareContact: "share", .autoArchived: "archived", .spam: "spam", .addExceptionWhenAddingContact: "exception", .suggestAddMembers: "members"]
        var flags: [String]
        var addable, inviter, requestTitle, requestDate: Bool
    }
    var width: CGFloat; var sidebar: Bool; var mode: String; var layout: String?; var peerId, accountId: String
    var messages: Int?; var peer, mainPeer, bot: Bool; var premium: Bool?
    var blocked, restricted, search, reporting, hidePin, photo, promo, translate, fee: Bool
    var tags: Int?; var requests: Int32?; var requesters: Int?
    var channel: Channel?; var topic: Topic?; var call: Call?; var pin: Pin?; var status: Status?
}

struct ChatTopicFacts: LoomEncodableRecord {
    var inherited, available, sidebar, saved, wasSaved, animated: Bool
    var layout: String?
    var width, y: CGFloat
}

enum ChatScreenHeaderLibrary {
    static func search(_ chatInteraction: ChatInteraction) -> ChatSearchInteractions {
        let context = chatInteraction.interactionContext
        return ChatSearchInteractions(jump: { [weak chatInteraction, messages = context.engine.messages] message, scroll in
            if messages.synchronouslyIsMessageDeletedInteractively(ids: [message.id]).isEmpty, messages.synchronouslyIsMessageDeletedRemotely(ids: [message.id]).isEmpty {
                messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
            }
            chatInteraction?.focusMessageId(nil, .init(messageId: message.id, string: nil), scroll ?? .center(id: 0, innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
        }, calendarAction: { [weak chatInteraction] date in
            chatInteraction?.jumpToDate(date)
        }, cancel: { [weak chatInteraction] in
            chatInteraction?.update({$0.updatedSearchMode(.init(inSearch: false))})
        }, searchRequest: { [weak chatInteraction] query, fromId, state, tags in
            guard let chatInteraction = chatInteraction else {
                return .never()
            }
            let chat = chatInteraction.chatLocation
            let location = SearchMessagesLocation.peer(peerId: chat.peerId, fromId: fromId, tags: chat.threadId == nil ? chatInteraction.mode.tagMask : nil, reactions: tags.map { $0.tag.reaction }, threadId: chat.threadId, minDate: nil, maxDate: nil)
            let floor = chatInteraction.hiddenChatsFloor
            let hiddenChatsContext = HiddenChatsContext.context(for: context.account)
            return context.engine.messages.searchMessages(location: location, query: query, state: state) |> map { result in
                let messages = result.0.messages.filter({ !($0.extendedMedia is TelegramMediaAction) && (floor == nil || hiddenChatsContext.isVisibleWithoutHistory($0, floor: floor!)) })
                return (messages, result.1, floor == nil ? result.0.totalCount : Int32(messages.count))
            }
        })
    }

    struct Panel {
        let state: ChatHeaderState
        let width: CGFloat
    }

    static func panel(_ interfaceState: ChatPresentationInterfaceState, chatInteraction: ChatInteraction, search: ChatSearchInteractions, topics: ChatHeaderState.MonoforumData?, sidebar: Bool, width: CGFloat, layout: ChatScreenLoomLayout) -> Panel? {
        let settings = interfaceState.peerStatus?.peerStatusSettings
        let fee = settings?.paidMessageStars ?? interfaceState.removePaidMessageFeeData?.amount
        let channel = interfaceState.peer as? TelegramChannel
        let call = interfaceState.groupCall
        let pin = interfaceState.pinnedMessageId
        let promo: EngineChatList.AdditionalItem.PromoInfo.Content?
        if case let .ad(kind)? = interfaceState.initialAction {
            promo = kind
        } else {
            promo = nil
        }
        let facts = ChatHeaderFacts(
            width: width, sidebar: sidebar, mode: ChatModePolicy.modeName(interfaceState.chatMode), layout: interfaceState.monoforumState.map { "\($0)" },
            peerId: "\(chatInteraction.peerId.toInt64())", accountId: "\(chatInteraction.interactionContext.peerId.toInt64())",
            messages: interfaceState.historyCount, peer: interfaceState.peer != nil, mainPeer: interfaceState.mainPeer != nil,
            bot: interfaceState.mainPeer?.isBot == true, premium: interfaceState.accountPeer?.isPremium, blocked: interfaceState.isBlocked == true,
            restricted: interfaceState.peer?.restrictionText(interfaceState.contentSettings) != nil,
            search: interfaceState.searchMode.inSearch, reporting: interfaceState.reportMode != nil, hidePin: interfaceState.hidePinnedMessage,
            photo: interfaceState.managedBotNeedsPhoto, promo: promo != nil, translate: interfaceState.translateState?.canTranslate == true,
            fee: fee != nil, tags: interfaceState.savedMessageTags?.tags.count, requests: interfaceState.inviteRequestsPending,
            requesters: interfaceState.inviteRequestsPendingPeers?.count,
            channel: channel.map { .init(admin: $0.adminRights != nil, creator: $0.flags.contains(.isCreator)) },
            topic: interfaceState.threadInfo.map { .init(closed: $0.isClosed, owned: $0.isOwnedByMe) },
            call: call?.data.map { .init(participants: $0.participantCount, joined: $0.groupCall != nil, scheduled: call?.activeCall.scheduleTimestamp != nil) },
            pin: pin.map { .init(dismissed: interfaceState.interfaceState.dismissedPinnedMessageId.contains($0.messageId), restricted: $0.message?.restrictedText(chatInteraction.interactionContext.contentSettings) != nil) },
            status: settings.map { settings in
                .init(flags: ChatHeaderFacts.Status.names.filter { settings.contains($0.key) }.map(\.value), addable: interfaceState.peerStatus?.canAddContact == true,
                      inviter: settings.botInviterId != nil, requestTitle: settings.requestChatTitle != nil, requestDate: settings.requestChatDate != nil)
            }
        )
        guard let plan = layout.request("panels", [facts.loomValue]),
              let width = plan["width"]?.asFiniteDouble else { return nil }
        func flag(_ name: String) -> Bool {
            plan[name]?.isTruthy == true
        }
        func pinned() -> ChatHeaderState.Value? {
            guard let pinnedMessageId = pin else { return nil }
            let translation: ChatLiveTranslateContext.State.Result?
            if let translate = interfaceState.translateState, let message = pinnedMessageId.message {
                translation = translate.pinnedTranslationResult(for: message, accountPeerId: chatInteraction.interactionContext.peerId)
            } else {
                translation = nil
            }
            return .pinned(pinnedMessageId, translation, doNotChangeTable: interfaceState.chatLocation.threadId != nil)
        }

        let value: ChatHeaderState.Value
        switch plan["panel"]?.asString {
        case "paid":
            guard let fee, let peer = interfaceState.peer else { return nil }
            value = .removePaidMessages(peer, fee)
        case "restart":
            value = .restartTopic
        case "photo":
            value = .setBotPhoto
        case "requests":
            guard let count = interfaceState.inviteRequestsPending, let peers = interfaceState.inviteRequestsPendingPeers else { return nil }
            value = .pendingRequests(Int(count), peers)
        case "promo":
            guard let promo else { return nil }
            value = .promo(promo)
        case "invitedBot":
            guard let settings else { return nil }
            var actions = settings.flags.intersection(.suspiciousPeer)
            if !flag("allowBlock") {
                actions.remove(.canBlock)
            }
            value = .report(autoArchived: settings.contains(.autoArchived), status: nil, invitedBot: actions)
        case "request":
            guard let settings, let requestChatTitle = settings.requestChatTitle, let date = settings.requestChatDate, let mainPeer = interfaceState.mainPeer else { return nil }
            value = .requestChat(requester: mainPeer.displayTitle, chat: requestChatTitle, date: date, isChannel: settings.requestChatIsChannel == true)
        case "contact":
            value = .addContact(block: flag("blockContact"), autoArchived: settings?.contains(.autoArchived) == true)
        case "report":
            value = .report(autoArchived: settings?.contains(.autoArchived) == true, status: nil)
        case "share":
            value = .shareInfo
        case "pinned":
            value = pinned() ?? .none
        case "search":
            let tags: [EmojiTag]?
            if flag("tags"), let savedMessageTags = interfaceState.savedMessageTags {
                tags = savedMessageTags.tags.compactMap { tag in
                    let file: TelegramMediaFile?
                    switch tag.reaction {
                    case .builtin:
                        file = chatInteraction.interactionContext.reactions.available?.enabled.first(where: { $0.value == tag.reaction })?.activateAnimation._parse()
                    case let .custom(fileId):
                        file = savedMessageTags.files[fileId]
                    case .stars:
                        return nil
                    }
                    guard let file else { return nil }
                    return EmojiTag(emoji: tag.reaction.string, tag: tag, file: file)
                }
            } else {
                tags = nil
            }

            let selected: EmojiTag?
            if let tag = interfaceState.searchMode.tag, case let .customTag(memoryBuffer, _) = tag {
                let tag = ReactionsMessageAttribute.reactionFromMessageTag(tag: memoryBuffer)
                selected = tags?.first(where: { $0.tag.reaction == tag })
            } else {
                selected = nil
            }

            value = .search(search, interfaceState.searchMode.peer?._asPeer(), interfaceState.searchMode.query, tags, selected, interfaceState.chatLocation)
        default:
            value = .none
        }

        let state = ChatHeaderState(
            main: value,
            pinnedBesideSearch: flag("beside") ? pinned() : nil,
            voiceChat: flag("voice") ? call : nil,
            translate: flag("translate") ? interfaceState.translateState : nil,
            botManager: flag("manager") ? interfaceState.connectedBot : nil,
            botAd: flag("ad") ? interfaceState.adMessage.map { .init(message: $0) } : nil,
            monoforumHorizontal: flag("horizontal") ? topics : nil
        )
        return Panel(state: state, width: CGFloat(width))
    }
}

extension ChatControllerView {
    var headerState: ChatHeaderState {
        return header.state
    }

    func updateHeader(_ interfaceState:ChatPresentationInterfaceState, _ animated:Bool) {
        let animated = animated && window != nil

        guard let screenLayout, let panel = ChatScreenHeaderLibrary.panel(interfaceState, chatInteraction: chatInteraction, search: searchInteractions, topics: monoforumHorizontalData, sidebar: forumSidebarMode, width: frame.width, layout: screenLayout) else { return }
        let state = panel.state
        state.measure(panel.width)
        header.updateState(state, animated: animated, width: panel.width)
        bubblesView.hasInlinePinnedMessage = state.canDisplayPinnedInline
        if view.superview != nil {
            updateFrame(frame, transition: animated ? .animated(duration: panelDuration, curve: .easeOut) : .immediate)
        } else if let screen = screenPlan() {
            updateHeaderInsets(screen, animated: animated)
        }
    }

    func handleForumSidebar(dismiss: Bool) {
        guard let plan = screenLayout?.request("sidebar", [.bool(forumSidebarOpen), .bool(dismiss)]) else { return }
        setForumSidebarOpen(plan["open"]?.isTruthy == true)
    }

    private func setForumSidebarOpen(_ open: Bool) {
        guard forumSidebarOpen != open else { return }
        forumSidebarOpen = open
        onForumSidebarToggle?(open)
    }

    @discardableResult
    func updateMonoforumState(state: MonoforumUIState?, items: [EngineChatList.Item], threadId: Int64?, sidebarMode: Bool, saved: Bool = false, wasSaved: Bool = false, inherited: Bool = false, available: Bool = false, animated: Bool) -> Bool {
        let origin = screenHost.slots.viewportOrigin
        let previous = monoforumColumn.map { $0.view.frame.offsetBy(dx: -origin.x, dy: -origin.y) } ?? .zero
        let facts = ChatTopicFacts(inherited: inherited, available: available, sidebar: sidebarMode, saved: saved, wasSaved: wasSaved, animated: animated,
                                   layout: state.map { "\($0)" }, width: previous.width, y: previous.minY)
        guard let plan = screenLayout?.request("topics", [facts.loomValue]), let duration = plan["duration"]?.asFiniteDouble else { return false }
        let animated = plan["animate"]?.isTruthy == true
        forumSidebarMode = plan["sidebar"]?.isTruthy == true
        bubblesView.showsForumSidebarButton = forumSidebarMode
        if forumSidebarMode {
            bubblesView.forumSidebarHandler = { [weak self] in
                self?.handleForumSidebar(dismiss: false)
            }
        } else {
            bubblesView.forumSidebarHandler = nil
        }
        if plan["close"]?.isTruthy == true {
            setForumSidebarOpen(false)
        }
        monoforumHorizontalData = plan["strip"]?.isTruthy == true ? .init(items: items, selected: threadId) : nil
        if plan["column"]?.isTruthy == true {
            if monoforumColumn == nil {
                guard let columnFrame = screenPlan(vertical: true)?.rect("monoforum") else { return false }
                if let column = ChatScreenMonoforumHost(frame: columnFrame, chatInteraction: chatInteraction) {
                    monoforumColumn = column
                    screenHost.slots.mount(.init(column.view), slot: .monoforum)
                    if animated, let offset = ChatScreenLoomLayout.point(plan["enter"]), let alpha = plan["alpha"]?.asFiniteDouble {
                        column.animateEntry(from: NSPoint(x: origin.x + offset.x, y: origin.y + offset.y),
                                            to: origin, alpha: CGFloat(alpha), duration: duration)
                    }
                }
            }
            monoforumColumn?.set(items: items, selected: threadId, chatInteraction: chatInteraction, animated: animated)
        } else if let column = monoforumColumn {
            let position = plan["slideOut"]?.isTruthy == true ? ChatScreenLoomLayout.point(plan["exit"]) : nil
            column.remove(to: position.map { NSPoint(x: $0.x + origin.x, y: $0.y + origin.y) }, animated: animated)
            monoforumColumn = nil
        }
        updateFrame(frame, transition: animated ? .animated(duration: duration, curve: .easeOut) : .immediate)
        let restore = plan["restore"]?.isTruthy == true
        if restore {
            setForumSidebarOpen(true)
        }
        return restore
    }

    func applySearchResponder() {
        header.applySearchResponder()
    }

    func mountHeader(_ screen: LoomRecord, transition: ContainedViewLayoutTransition) {
        let origin = screenHost.slots.viewportOrigin
        let project: (NSRect) -> NSRect = { $0.offsetBy(dx: origin.x, dy: origin.y) }
        guard let bar = screen.rect("bar"), let headerRect = screen.rect("header") else { return }
        bubblesView.updateLayout(frame: project(bar), transition: transition)

        if header.hasDocumentContent {
            let headerFrame = project(headerRect)
            header.measure(headerFrame.width)

            let headerTransition: ContainedViewLayoutTransition = header.hasLayout ? transition : .immediate
            header.updateLayout(size: headerFrame.size, containerFrame: headerFrame, inlinePinnedFrame: screen.rect("pinned").map(project), transition: headerTransition)
        }
    }

    func mountTopics(_ screen: LoomRecord, transition: ContainedViewLayoutTransition) {
        if let rect = screen.rect("monoforum") {
            let origin = screenHost.slots.viewportOrigin
            monoforumColumn?.updateLayout(frame: rect.offsetBy(dx: origin.x, dy: origin.y), transition: transition)
        }
    }
}
