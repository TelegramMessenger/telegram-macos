import LocalAnimations; import Foundation
import PlatformServices; import FoundationUtils
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramCore
import InputDataUI
import LoomApp
import LoomUI
import InAppSettings
import TelegramTheme
import HiddenChats
import FeatureNavigation

final class ChatListLoomFolders {
    private var filters: [ChatListFilter] = []
    private var counters = ChatListFilterBadges(filters: [])
    private var select: ((ChatListFilter) -> Void)?
    private var storyReveal: StoryRevealModel?
    var forwardListScroll: ((PlatformInputEvent) -> Void)?
    private var menuRequest: Disposable?
    private(set) var menuProgress: LoomSpinnerBinding?
    let folderText = ChatListFolderStripText()
    private(set) var screen: LoomScreenController?
    private var didLayout = false
    private var lastFolders: [Value] = []
    private var artwork: [EmojiFrameRegistration] = []
    private var folderDrop: ChatListFolderDropTarget?

    func set(_ data: FilterData, context: any AccountContextProtocol, select: ((ChatListFilter) -> Void)? = nil, storyReveal: StoryRevealModel? = nil) {
        menuRequest?.dispose()
        menuRequest = nil
        filters = data.tabs
        counters = data.badges
        self.select = select
        self.storyReveal = storyReveal
        if screen == nil {
            let state: [String: Value] = ["smoothText": .bool(context.window.backingScaleFactor == 1)]
            guard let screen = LoomScreens.controller("chatlist.folders", context: context, state: state) as? LoomScreenController else { return }
            screen.isEmbeddedPage = true
            self.screen = screen
            screen.onEvent = { [weak self] event, args in
                guard let self, let value = args.first else { return }
                self.folderDrop?.handle(event, args)
                guard let index = value.asInt, self.filters.indices.contains(index) else { return }
                let tab = self.filters[index]
                if event == "openFolder" { self.select?(tab) }
                guard event == "showFolderMenu", !ChatListAgentsFolder.isAgents(tab) else { return }
                let pointer = self.screen?.platformView?.menuInput ?? Platform.current.input.currentEvent
                let unread = tab == .allChats ? nil : self.counters.count(for: tab)?.count
                let muted = context.engine.peers.currentChatListFilters() |> take(1) |> mapToSignal { filters -> Signal<Bool, NoError> in
                    guard let data = filters.first(where: { $0.folderId == tab.folderId })?.data else { return .single(false) }
                    let visibility = HiddenChatsContext.context(for: context.account).current
                    return PeerMuteRules.allMuted(context.engine, peerIds: data.includePeers.peers.filter { visibility.allowsActivity(from: $0) }, serverNow: context.timestamp)
                }
                self.menuRequest?.dispose()
                self.menuRequest = (muted |> deliverOnMainQueue).start(next: { [weak self] allMuted in
                    let items = AppActions.perform(.chatListFilterContextMenuItems, context, (tab, unread, allMuted)) ?? []
                    self?.showMenu(items, tab: tab, event: pointer)
                })
            }
            screen.loadViewIfNeeded()
            attach(screen, context: context)
        }
        if let view = screen?.platformView, view.window != nil, view.bounds.width > 0 { didLayout = true }
        let colors = theme.colors
        let appearance = folderText.appearanceRevision(colors: [colors.border, colors.accent, colors.grayText, colors.text], family: LoomFontFamily.current.id)
        var artwork: [EmojiFrameRegistration] = []
        let tabs = filters.map { tab -> Value in
            let id = String(tab.folderId), badge = counters.count(for: tab)
            return ["id": .string(id), "title": .string(tab.title), "icon": .string(FolderIcon(tab).emoticon.iconName), "entities": tab.titleEmoji(context: context, artwork: &artwork).entities,
                    "isAgents": .bool(ChatListAgentsFolder.isAgents(tab)),
                    "matchesSelection": .bool(tab == data.filter), "unreadCount": badge.map { .int($0.count) } ?? .null,
                    "hasUnmutedUnread": .bool(badge?.hasUnmutedUnread == true)]
        }
        let facts: [Value] = [.list(tabs), .bool(context.isPremium), .int(appearance)]
        guard facts != lastFolders else { return }
        (lastFolders, self.artwork) = (facts, artwork)
        screen?.handle("folders", [facts[0], facts[1], .bool(didLayout), facts[2]])
    }

    private func attach(_ screen: LoomScreenController, context: any AccountContextProtocol) {
        guard let view = screen.platformView else { return }
        folderDrop = ChatListFolderDropTarget(context: context, screen: screen, scrollId: "folderStrip", horizontal: true, targets: { [weak self, weak screen] in
            guard let self, let page = screen?.platformView else { return [] }
            return ChatListFolderDropTarget.stripTargets(self.filters, in: page)
        })
        view.shouldScroll = { [weak self] event in
            event.platformEvent.flatMap { self?.handleStripScroll($0) } != true
        }
        view.onHostScrollWheel = { [weak self] event in
            event.platformEvent.flatMap { self?.forwardStoryScrollIfTracking($0) } == true
        }
        view.horizontalScrollClaim = { [weak view] point in
            guard let view else { return false }
            return view.bounds.contains(view.convert(point, from: nil))
        }
        view.onHostHide = { [weak self] in
            self?.folderDrop?.exit()
        }
        view.onWindowChange = { [weak self] change in
            guard let self else { return }
            switch change {
            case let .backingProperties(window):
                self.screen?.set("smoothText", .bool(window.backingScaleFactor == 1))
            case .attachment(nil):
                self.menuProgress?.cancel()
                self.folderDrop?.exit()
            case .attachment:
                break
            }
        }
    }

    func showMenu(_ items: [ContextMenuItem], tab: ChatListFilter, event: PlatformInputEvent?) {
        guard menuProgress?.isActive != true, let screen, let view = screen.platformView else { return }
        let key = String(tab.folderId)
        let id = "folder." + key
        menuProgress = LoomSpinnerBinding { [weak view] pending in
            view?.publish("pendingFolder", .string(pending ? key : ""))
        }
        guard let event, let anchor = view.popoverAnchor(id: id), !LoomMenuPresenter.isShown else { return }
        track(items)
        LoomMenuHost.present(items, event: event, for: anchor)
    }

    private func track(_ items: [ContextMenuItem]) {
        for item in items {
            track(item.documentSubmenu?.items ?? [])
            guard let handler = item.handler else { continue }
            item.handler = { [weak self] in
                guard let self, self.menuProgress?.isActive != true else { return }
                LoomSpinnerBinding.during(self.menuProgress, perform: handler)
            }
        }
    }

    func updatePagingPosition(_ position: CGFloat, animated: Bool) {
        _ = screen?.handle("page", [.double(Double(position)), .bool(animated)])
    }

    private func handleStripScroll(_ event: PlatformInputEvent) -> Bool {
        if forwardStoryScrollIfTracking(event) { return true }
        let delta = event.scrollingDeltaY
        guard delta != 0, event.hasPreciseScrollingDeltas else { return false }
        return screen?.handle("scrollStrip", [.double(Double(delta))]) == true
    }

    private func forwardStoryScrollIfTracking(_ event: PlatformInputEvent) -> Bool {
        guard case .moving = storyReveal?.presentation, let forwardListScroll else {
            return false
        }
        forwardListScroll(event)
        return true
    }

    deinit {
        folderDrop?.exit()
        menuProgress?.cancel()
        menuRequest?.dispose()
    }
}
