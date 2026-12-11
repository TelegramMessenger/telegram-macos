import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import LocalAnimations
import ColorPalette
import ShortPeerRow

enum ChatListChromeLoomLibrary {
    struct Folders: Equatable {
        let tabs: Value
        let isPremium: Bool

        var arguments: [Value] {
            [tabs, .bool(isPremium)]
        }
    }

    static func folders(tabs: [ChatListFilter], selected: ChatListFilter, counters: ChatListFilterBadges, isPremium: Bool,
                        presentation: TelegramPresentationTheme, text: ChatListFolderStripText) -> Folders {
        var records: [Value] = []
        var titles: Set<String> = []
        var badges: Set<String> = []
        for tab in tabs {
            let id = "\(ChatListUIHooks.shared.chatListFilterId(tab))"
            let titleText = tab.title
            let unread = counters.count(for: tab)
            let count = unread?.count ?? 0
            let isSelected = tab == selected
            let colors = presentation.colors
            let title = text.title(titleText, entities: tab.entities, isPremium: isPremium, animatesEmoji: tab.enableAnimations,
                                   color: isSelected ? colors.text : colors.grayText, id: id)
            titles.insert(id)
            var fields: [String: Value] = [
                "id": .string(id),
                "spans": title.spans,
                "titleWidth": .double(title.size.width),
                "titleHeight": .double(title.size.height),
                "title": .string(titleText),
                "unreadCount": .int(count),
                "matchesSelection": .bool(isSelected),
                "isAgents": .bool(ChatListAgentsFolder.isAgents(tab)),
            ]
            if count > 0 {
                let fill = isSelected || unread?.hasUnmutedUnread == true ? colors.accent : colors.badgeMuted
                let badge = text.badge(count.prettyNumber, fill: fill, ink: colors.background, id: id)
                badges.insert(id)
                fields["badgeSpans"] = badge.spans
                fields["badgeWidth"] = .double(badge.size.width)
                fields["badgeHeight"] = .double(badge.size.height)
            }
            records.append(.record(fields))
        }
        text.retain(titles: titles, badges: badges)
        return Folders(tabs: .list(records), isPremium: isPremium)
    }

    static func hex(_ color: NSColor) -> String {
        color.loomSRGBHex(uppercase: false)
    }

    static func swipeOptions(entry: UIChatListEntry, groupId: EngineChatList.Group, context: any AccountContextProtocol) -> (leading: Value, trailing: Value) {
        guard case let .chat(item, _, addition, filter, _, _, _, _, _, _, _, _) = entry, addition == nil, !context.isFrozen, context.layout != .minimisize else {
            return (.list([]), .list([]))
        }
        let peerId = item.renderedPeer.peerId
        guard peerId != context.peerId, peerId != servicePeerId, peerId != verifyCodePeerId else {
            return (.list([]), .list([]))
        }
        let peer = item.renderedPeer.peers[peerId]?._asPeer()
        let isForum = peer?.isForumOrMonoForum == true
        let unreadCount = item.readCounters?.count ?? 0
        let markedUnread = item.readCounters?.markedUnread ?? false
        let hasBadge = unreadCount > 0 || markedUnread
        let isSecret = peer is TelegramSecretChat
        let canToggleUnread = groupId == .root && (!isForum || hasBadge || item.hasUnseenMentions || markedUnread)
        let markAsUnread = !isSecret && !markedUnread && !hasBadge && !item.hasUnseenMentions && !isForum
        if case let .forum(threadId) = item.id, let data = item.threadData {
            let permissions = (peer as? TelegramChannel).map { ForumTopicActionPermissions(threadId: threadId, ownedByMe: data.isOwnedByMe, managesTopics: $0.hasPermission(.manageTopics), deletesMessages: $0.hasPermission(.deleteAllMessages)) }
            return chatSwipeOptions(isPinned: entry.index.pinningIndex != nil, isMuted: item.isMuted, archived: groupId != .root, isTopic: true, isClosedTopic: data.isClosed, canCloseTopic: permissions?.canClose == true, canDeleteTopic: permissions?.canDelete == true, allChats: filter == .allChats, canToggleUnread: canToggleUnread, markAsUnread: markAsUnread)
        }
        return chatSwipeOptions(isPinned: entry.index.pinningIndex != nil, isMuted: item.isMuted, archived: groupId != .root, isTopic: false, isClosedTopic: false, canCloseTopic: false, canDeleteTopic: false, allChats: filter == .allChats, canToggleUnread: canToggleUnread, markAsUnread: markAsUnread)
    }

    static func swipeOptions(_ item: ChatListRowItem) -> (leading: Value, trailing: Value) {
        guard item.hasRevealState, !item.isAd, !item.context.isFrozen, !item.usesCompactLayout else {
            return (.list([]), .list([]))
        }
        if item.groupId == .root {
            return chatSwipeOptions(isPinned: item.isPinned, isMuted: item.isMuted, archived: item.associatedGroupId != .root, isTopic: item.isTopic, isClosedTopic: item.isClosedTopic, canCloseTopic: item.canCloseTopic, canDeleteTopic: item.canDeleteTopic, allChats: item.filter == .allChats, canToggleUnread: item.canToggleUnread, markAsUnread: item.markAsUnread)
        }
        let colors = theme.colors
        func option(_ id: String, _ title: String, _ color: NSColor, _ iconColor: NSColor, fill: Bool = false) -> Value {
            swipeOption(id, title, color, iconColor, fill: fill)
        }
        let collapse = option("collapse", L.chatList.revealActionCollapse, colors.revealAction_inactive_background, colors.revealAction_inactive_foreground)
        var leading: [Value] = []
        if let hideStatus = item.hideStatus {
            switch hideStatus {
            case .hidden:
                leading.append(option("unhide", L.chatList.revealActionPin, colors.revealAction_constructive_background, colors.revealAction_constructive_foreground))
            default:
                leading.append(option("hide", L.chatList.revealActionHide, colors.revealAction_inactive_background, colors.revealAction_neutral1_foreground, fill: true))
            }
        }
        return (.list(leading), .list([collapse]))
    }

    static func swipeOption(_ id: String, _ title: String, _ color: NSColor, _ iconColor: NSColor, destructive: Bool = false, fill: Bool = false) -> Value {
        .record([
            "id": .string(id), "title": .string(title),
            "color": .string(hex(color)), "iconColor": .string(hex(iconColor)), "textColor": .string(hex(theme.colors.grayText)),
            "destructive": .bool(destructive), "fill": .bool(fill),
            "closeOnUpdate": .bool(id == "read" || id == "unread"),
            "animationGroup": .string(ChatListRevealKey.actions[id].map { String($0.animationKey) } ?? id),
        ])
    }

    private struct SwipeMemo {
        var palette: ColorPalette?
        var language: TelegramLocalization?
        var options: [Int: (leading: Value, trailing: Value)] = [:]
    }

    private static let swipeMemo = Atomic(value: SwipeMemo())

    static func chatSwipeOptions(isPinned: Bool, isMuted: Bool, archived: Bool, isTopic: Bool, isClosedTopic: Bool, canCloseTopic: Bool, canDeleteTopic: Bool, allChats: Bool, canToggleUnread: Bool, markAsUnread: Bool) -> (leading: Value, trailing: Value) {
        var bits = 0
        for (i, flag) in [isPinned, isMuted, archived, isTopic, isClosedTopic, canCloseTopic, canDeleteTopic, allChats, canToggleUnread, markAsUnread].enumerated() where flag {
            bits |= 1 << i
        }
        let palette = theme.colors
        let language = appCurrentLanguage
        if let hit = swipeMemo.with({ $0.palette === palette && $0.language === language ? $0.options[bits] : nil }) {
            return hit
        }
        let options = makeChatSwipeOptions(isPinned: isPinned, isMuted: isMuted, archived: archived, isTopic: isTopic, isClosedTopic: isClosedTopic, canCloseTopic: canCloseTopic, canDeleteTopic: canDeleteTopic, allChats: allChats, canToggleUnread: canToggleUnread, markAsUnread: markAsUnread)
        _ = swipeMemo.modify { memo in
            var memo = memo.palette === palette && memo.language === language ? memo : SwipeMemo(palette: palette, language: language)
            memo.options[bits] = options
            return memo
        }
        return options
    }

    private static func makeChatSwipeOptions(isPinned: Bool, isMuted: Bool, archived: Bool, isTopic: Bool, isClosedTopic: Bool, canCloseTopic: Bool, canDeleteTopic: Bool, allChats: Bool, canToggleUnread: Bool, markAsUnread: Bool) -> (leading: Value, trailing: Value) {
        let colors = theme.colors
        func option(_ id: String, _ title: String, _ color: NSColor, _ iconColor: NSColor, destructive: Bool = false, fill: Bool = false) -> Value {
            swipeOption(id, title, color, iconColor, destructive: destructive, fill: fill)
        }
        let pin = isPinned
            ? option("unpin", L.chatList.swipingUnpin, colors.revealAction_constructive_background, colors.revealAction_constructive_foreground)
            : option("pin", L.chatList.swipingPin, colors.revealAction_constructive_background, colors.revealAction_constructive_foreground)
        let mute = isMuted
            ? option("unmute", L.chatList.swipingUnmute, colors.revealAction_neutral2_background, colors.revealAction_neutral2_foreground)
            : option("mute", L.chatList.swipingMute, colors.revealAction_neutral2_background, colors.revealAction_neutral2_foreground)
        let delete = option("delete", L.chatList.swipingDelete, colors.revealAction_destructive_background, colors.revealAction_destructive_foreground, destructive: true)
        let archive = archived
            ? option("unarchive", L.chatList.swipingUnarchive, colors.revealAction_inactive_background, colors.revealAction_inactive_foreground, fill: true)
            : option("archive", L.chatList.swipingArchive, colors.revealAction_inactive_background, colors.revealAction_inactive_foreground, fill: true)
        var trailing: [Value] = []
        if isTopic {
            for action in ForumTopicSwipePolicy.actions(isMuted: isMuted, isClosed: isClosedTopic, canClose: canCloseTopic, canDelete: canDeleteTopic) {
                switch action {
                case .mute, .unmute: trailing.append(mute)
                case .delete: trailing.append(delete)
                case .close, .reopen:
                    trailing.append(isClosedTopic
                        ? option("reopenTopic", L.chatList.rowViewReopen, colors.revealAction_inactive_background, colors.revealAction_inactive_foreground)
                        : option("closeTopic", L.chatList.rowViewClose, colors.revealAction_inactive_background, colors.revealAction_inactive_foreground))
                }
            }
        } else {
            trailing.append(pin)
            trailing.append(delete)
            if allChats { trailing.append(archive) }
        }
        var leading: [Value] = []
        if !isTopic, canToggleUnread {
            leading.append(markAsUnread
                ? option("unread", L.chatList.swipingUnread, colors.revealAction_accent_background, colors.revealAction_accent_foreground)
                : option("read", L.chatList.swipingRead, colors.revealAction_inactive_background, colors.revealAction_neutral1_foreground))
        }
        return (.list(leading), .list(trailing))
    }

    static func emptyText(filter: ChatListFilter, mode: PeerListMode) -> String {
        if case .filter = filter {
            return L.chatList.filterEmpty
        }
        if case .forum = mode {
            return L.chatList.emptyForum
        }
        return L.chatList.emptyText
    }

    static func showsEmptyForumActions(mode: PeerListMode, layout: SplitViewState, peer: Peer?) -> Bool {
        if case .forum = mode, layout != .minimisize {
            return peer?.groupAccess.isCreator == true
        }
        return false
    }

    static func stateRecord(entry: UIChatListEntry, item: ChatListRow? = nil, key: String? = nil) -> [String: Value]? {
        switch entry {
        case let .empty(filter, mode, layout, peer, hideContent):
            let isForum: Bool
            if case .forum = mode {
                isForum = true
            } else {
                isForum = false
            }
            let spokenText: String
            if hideContent || layout == .minimisize {
                spokenText = ""
            } else {
                let text = emptyText(filter: filter, mode: mode)
                let body = MarkdownAttributeSet(font: .normal(.title), textColor: .black)
                let bold = MarkdownAttributeSet(font: .medium(.title), textColor: .black)
                spokenText = parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(body: body, bold: bold, link: body, linkAttribute: { _ in nil })).string
            }
            return [
                "kind": .string("empty"),
                "isFolder": .bool(filter != .allChats),
                "isForum": .bool(isForum),
                "isCreator": .bool(peer?.peer.groupAccess.isCreator == true),
                "compactLayout": .bool(layout == .minimisize),
                "hideContent": .bool(hideContent),
                "spokenText": .string(spokenText),
            ]
        case let .grace(canClose):
            let row = item as? ChatListGraceRowItem
            return [
                "kind": .string("graceBanner"),
                "close": .bool(canClose),
                "label": row?.accessibilityLabel.map(Value.string) ?? .null,
                "value": row?.accessibilityValue.map(Value.string) ?? .null,
                "fill": .string(ChatListLoomRows.hex(theme.colors.background.withAlphaComponent(0.4))),
                "stroke": .string(ChatListLoomRows.hex(theme.colors.border)),
            ]
        case let .custom(action):
            let icon = key.flatMap { key in action.icon.map { ChatListLoomLibrary.bannerIcon(key, image: $0) } }
            return [
                "kind": .string("banner"),
                "title": ChatListLoomRows.spans(action.text, base: theme.colors.text),
                "info": ChatListLoomRows.spans(action.info, base: theme.colors.grayText),
                "close": .bool(action.canDismiss),
                "icon": .string(icon ?? ""),
                "label": .string(action.text.string),
                "fill": .string(ChatListLoomRows.hex(theme.colors.background.withAlphaComponent(0.4))),
                "stroke": .string(ChatListLoomRows.hex(theme.colors.border)),
                "pressFill": .string(ChatListLoomRows.hex(theme.colors.grayForeground.withAlphaComponent(0.1))),
            ]
        case let .birthdays(birthdays):
            guard let item, item is ChatListBirthdayNotice else { return nil }
            let avatars: [Value] = birthdays.prefix(2).map {
                .string(LoomPeerAvatars.contentName($0.peer.id, size: 30, inset: 8, clipped: false))
            }
            return [
                "kind": .string("birthday"),
                "avatars": .list(avatars),
                "fill": .string(ChatListLoomRows.hex(theme.colors.background.withAlphaComponent(0.4))),
                "stroke": .string(ChatListLoomRows.hex(theme.colors.border)),
                "label": .string(item.accessibilityLabel ?? ""),
                "value": .string(item.accessibilityValue ?? ""),
            ]
        case let .suspicious(session):
            return [
                "kind": .string("session"),
                "device": .string(session.device),
                "location": .string(session.location),
                "acceptColor": .string(ChatListLoomRows.hex(theme.colors.accent)),
                "revokeColor": .string(ChatListLoomRows.hex(theme.colors.redUI)),
                "fill": .string(ChatListLoomRows.hex(theme.colors.background.withAlphaComponent(0.4))),
                "stroke": .string(ChatListLoomRows.hex(theme.colors.border)),
            ]
        case .systemDeprecated:
            let row = item as? ChatListSystemDeprecatedItem
            return [
                "kind": .string("deprecated"),
                "label": row?.accessibilityLabel.map(Value.string) ?? .null,
                "value": row?.accessibilityValue.map(Value.string) ?? .null,
            ]
        case .sharedFolderUpdated:
            guard let row = item as? ChatListFolderUpdatedRowItem else { return nil }
            return [
                "kind": .string("notice"),
                "folderUpdate": .bool(true),
                "title": .string(row.title.string),
                "titleColor": .string(ChatListLoomRows.hex(theme.colors.accent)),
                "label": row.accessibilityLabel.map(Value.string) ?? .null,
                "fill": .string(ChatListLoomRows.hex(theme.colors.background)),
                "pressFill": .string(ChatListLoomRows.hex(theme.colors.grayTransparent)),
            ]
        case .auction:
            guard let row = item as? ChatListAuctionInfoItem else { return nil }
            return [
                "kind": .string("notice"),
                "title": ChatListLoomRows.chipSpans(row.title, base: theme.colors.text, block: nil, anyFile: true),
                "info": ChatListLoomRows.spans(row.status, base: theme.colors.grayText),
                "titleHeight": .double(Double(row.titleLayout?.size.height ?? 0)),
                "label": .string(row.accessibilityLabel.map(TGUIKitAccessibility.trimmingTrailingChevron) ?? ""),
                "auctionStatusValue": .string(row.accessibilityValue.map(TGUIKitAccessibility.trimmingTrailingChevron) ?? ""),
                "buttonFill": .string(ChatListLoomRows.hex(theme.colors.accent)),
                "buttonPress": .string(ChatListLoomRows.hex(theme.colors.accent.lighter())),
                "buttonInk": .string(ChatListLoomRows.hex(theme.colors.underSelectedColor)),
                "fill": .string(ChatListLoomRows.hex(theme.colors.background)),
            ]
        case let .loading(filter):
            return [
                "kind": .string("loading"),
                "isFolder": .bool(filter != .allChats),
            ]
        default:
            return nil
        }
    }

    static func implementStateActions(in libraries: LoomLibraries, item: @escaping (String) -> ChatListRow?, window: @escaping () -> Window? = { nil }) {
        let miniAppMenu = ChatListMiniAppMenu()
        libraries.implementAction("chatListChrome.miniAppMenu") { args, call in
            guard args.count == 2, let key = args[0].asString, let text = args[1].asString,
                  let view = call.origin as? LoomView else { return }
            miniAppMenu.show(key: key, text: text, in: view)
        }
        libraries.implementAction("chatListChrome.emptyLink") { args, _ in
            guard args.count == 2, args[1].text == "filter", let row = item(args[0].text) as? ChatListEmptyRowItem else { return }
            row.openFilterSettings(row.filter)
        }
        libraries.implementAction("chatListChrome.createTopic") { args, _ in
            guard let row = args.first.flatMap({ item($0.text) }) as? ChatListEmptyRowItem else { return }
            row.createTopic()
        }
        libraries.implementAction("chatListChrome.bannerOpen") { args, call in
            guard let key = args.first?.text else { return }
            let birthdaySource: (() -> NSView?)? = (call.origin as? LoomView).map { view in
                { [weak view] in view?.interactionView(id: key + "-card") }
            }
            switch item(key) {
            case let row as ChatListGraceRowItem: row.invoke()
            case let row as ChatListTextActionRowItem: row.invoke()
            case let row as ChatListBirthdayItem: row.invoke(morphSource: birthdaySource)
            case let row as ChatListAddBirthdayItem: row.pickDate(morphSource: birthdaySource)
            case let row as ChatListAuctionInfoItem: row.invoke()
            case let row as ChatListFolderUpdatedRowItem: row.action()
            case let row as ChatListSystemDeprecatedItem:
                if let window = window() { row.confirm(window: window) }
            default: break
            }
        }
        libraries.implementAction("chatListChrome.bannerClose") { args, _ in
            switch args.first.flatMap({ item($0.text) }) {
            case let row as ChatListGraceRowItem: row.dismiss()
            case let row as ChatListTextActionRowItem: row.dismiss()
            case let row as ChatListBirthdayItem: row.dismiss()
            case let row as ChatListAddBirthdayItem: row.dismiss()
            case let row as ChatListFolderUpdatedRowItem: row.hide()
            default: break
            }
        }
        weak var activeReview: LoomModalController?
        libraries.implementAction("chatListChrome.reviewSession") { args, _ in
            guard activeReview == nil, let key = args.first?.asString,
                  let row = item(key) as? SuspiciousAuthRowItem, let window = window() else { return }
            let sessionId = row.sessionId
            let review = row.review { (item(key) as? SuspiciousAuthRowItem)?.sessionId == sessionId }
            guard let review else { return }
            activeReview = review
            showModal(with: review, for: window)
        }
        libraries.implementAction("chatListChrome.disableForum") { args, _ in
            guard let row = args.first.flatMap({ item($0.text) }) as? ChatListEmptyRowItem else { return }
            row.switchOffForum()
        }
    }

    static func implementAppearance(in libraries: LoomLibraries, refresh: @escaping (TelegramPresentationTheme) -> Void) {
        var presentation = theme
        libraries.implementSource("chatListChrome.appearance") { _, call, update in
            var revision = call.current.asInt ?? 0
            let disposable = (appearanceSignal |> deliverOnMainQueue).start(next: { appearance in
                presentation = appearance.presentation
                revision += 1
                update(.int(revision))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("chatListChrome.refreshCaptions") { _, _ in
            refresh(presentation)
        }
    }

    static func performSwipe(_ action: String, item: ChatListRowItem) {
        switch action {
        case "closeTopic", "reopenTopic": item.toggleClosedTopic()
        case "pin", "unpin": item.togglePinned()
        case "mute", "unmute": item.toggleMuted()
        case "delete": item.delete()
        case "read", "unread": item.toggleUnread()
        case "archive", "unarchive": item.toggleArchive()
        case "hide", "unhide": item.toggleHideArchive()
        case "collapse": item.collapseOrExpandArchive()
        default: break
        }
    }

    static func implementRowActions(in libraries: LoomLibraries, item: @escaping (String) -> ChatListRowItem?) {
        libraries.implementAction("chatListChrome.swipe") { args, _ in
            guard args.count == 2, let row = item(args[0].text) else { return }
            performSwipe(args[1].text, item: row)
        }
    }

    static func make(folders view: ChatListLoomFoldersView) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatListChrome])
        libraries.implementAction("chatListChrome.selectFolder") { [weak view] args, _ in
            guard let index = args.first?.asInt, let item = view?.item, index >= 0, index < item.tabs.count else { return }
            item.action?(item.tabs[index])
        }
        libraries.implementAction("chatListChrome.moveFolder") { [weak view] args, _ in
            guard args.count == 2, let from = args[0].asInt, let to = args[1].asInt, from != to, let context = view?.item?.context else { return }
            _ = context.engine.peers.updateChatListFiltersInteractively({ state in
                var state = state
                state.move(at: from, to: to)
                return state
            }).start()
        }
        libraries.implementAction("chatListChrome.folderMenu") { [weak view] args, call in
            guard let index = args.first?.asInt, let view, let item = view.item, index >= 0, index < item.tabs.count else { return }
            let tab = item.tabs[index]
            let unreadCount = tab == .allChats ? nil : item.counters.count(for: tab)?.count
            let event = (call.origin as? LoomView)?.menuEvent ?? NSApp.currentEvent
            view.menuDisposable.set(item.menuItems(for: tab, unreadCount: unreadCount).start(next: { [weak view] items in
                view?.showMenu(items, tab: tab, event: event)
            }))
        }
        libraries.implementAction("chatListChrome.menuPick") { [weak view] args, _ in
            guard let id = args.first else { return }
            view?.menus.pick(id)
        }
        return libraries
    }
}
