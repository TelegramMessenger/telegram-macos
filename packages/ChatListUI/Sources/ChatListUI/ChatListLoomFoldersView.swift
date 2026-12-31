import LocalAnimations; import Foundation
import PlatformServices; import FoundationUtils
import SwiftSignalKit
import TelegramContext
import TelegramCore
import InputDataUI
import LoomApp
import LoomUI

final class ChatListLoomFolders {
    private(set) var item: ChatListRevealItem?
    var forwardListScroll: ((PlatformInputEvent) -> Void)?
    let menus = ChatListRowLoomMenu()
    let menuDisposable = MetaDisposable()
    private(set) var menuProgress: LoomSpinnerBinding?
    let folderText = ChatListFolderStripText()
    private(set) var screen: LoomScreenController?
    private var didLayout = false
    private var lastFolders: [Value] = []
    private var folderDrop: ChatListFolderDropTarget?, folderDropHost: AnyObject?

    func set(item: ChatListRevealItem) {
        guard self.item !== item || screen == nil else { return }
        self.item = item
        guard let context = item.context else { return }
        if screen == nil {
            let state: [String: Value] = ["smoothText": .bool(context.window.backingScaleFactor == 1)]
            guard let screen = LoomScreens.controller("chatlist.folders", context: context, state: state, native: ["images": ChatListRowLoomMenu.emojiImages(context: context)]) as? LoomScreenController else { return }
            screen.isEmbeddedPage = true
            self.screen = screen
            screen.onEvent = { [weak self] event, args in
                guard let self, let value = args.first, let item = self.item else { return }
                if event == "pickFolderAction" {
                    guard self.menuProgress?.isActive != true else { return }
                    LoomSpinnerBinding.during(self.menuProgress) { self.menus.pick(value) }
                    return
                }
                guard let index = value.asInt, item.tabs.indices.contains(index) else { return }
                let tab = item.tabs[index]
                if event == "openFolder" { item.action?(tab) }
                if event == "showFolderMenu" {
                    let pointer = self.screen?.loomView?.menuInput ?? Platform.current.input.currentEvent
                    let unread = tab == .allChats ? nil : item.counters.count(for: tab)?.count
                    self.menuDisposable.set(item.menuItems(for: tab, unreadCount: unread).start(next: { [weak self] in
                        self?.showMenu($0, tab: tab, event: pointer)
                    }))
                }
            }
            screen.loadViewIfNeeded()
            if let view = screen.loomView {
                attach(screen, view: view, context: context)
            }
        }
        if let view = screen?.loomView, view.window != nil, view.bounds.width > 0 { didLayout = true }
        let colors = item.presentation.colors
        let appearance = folderText.appearanceRevision(colors: [colors.border, colors.accent, colors.grayText, colors.text], family: LoomFontFamily.current.id)
        let tabs = item.tabs.map { tab -> Value in
            let id = String(tab.folderId), badge = item.counters.count(for: tab)
            return ["id": .string(id), "title": .string(tab.title), "icon": .string(FolderIcon(tab).emoticon.iconName), "entities": LoomInputRichText.displayRecords(tab.entities),
                    "animatesEmoji": .bool(tab.enableAnimations), "isAgents": .bool(ChatListAgentsFolder.isAgents(tab)),
                    "matchesSelection": .bool(tab == item.selected), "unreadCount": badge.map { .int($0.count) } ?? .null,
                    "hasUnmutedUnread": .bool(badge?.hasUnmutedUnread == true),
                    "badgeFilterRevision": badge.map { .int(folderText.badgeFilterRevision($0.filter, id: id)) } ?? .null]
        }
        folderText.retain(titles: Set(item.tabs.map { String($0.folderId) }))
        let facts: [Value] = [.list(tabs), .bool(context.isPremium), .int(appearance)]
        guard facts != lastFolders else { return }
        lastFolders = facts
        screen?.handle("folders", [facts[0], facts[1], .bool(didLayout), facts[2]])
    }

    private func attach(_ screen: LoomScreenController, view: LoomView, context: any AccountContextProtocol) {
        folderDrop = ChatListFolderDropTarget(context: context, screen: screen, scrollId: "folderStrip", horizontal: true, targets: { [weak self, weak screen] in
            guard let self, let page = screen?.platformView, let item = self.item else { return [] }
            return ChatListFolderDropTarget.stripTargets(item.tabs, in: page)
        })
        folderDropHost = folderDrop.flatMap { Hosts.current.acceptDrops($0, on: view) }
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
        guard menuProgress?.isActive != true, let screen, let view = screen.loomView else { return }
        let key = String(tab.folderId)
        let id = "folder." + key
        menuProgress = LoomSpinnerBinding { [weak view] pending in
            view?.publish("pendingFolder", .string(pending ? key : ""))
        }
        let options = LoomMenuOptions(event: event, anchor: view.popoverAnchor(id: id))
        menus.present(items, in: view, options: options) { records in
            _ = screen.handle("folderMenuItems", [records])
        }
    }

    func updatePagingPosition(_ position: CGFloat, animated: Bool) {
        _ = screen?.handle("page", [.double(Double(position)), .bool(animated)])
    }

    private func handleStripScroll(_ event: PlatformInputEvent) -> Bool {
        if forwardStoryScrollIfTracking(event) { return true }
        let delta = event.scrollingDeltaY
        guard delta != 0, event.hasPreciseScrollingDeltas, let loomView = screen?.loomView, let strip = loomView.element(id: "folderStrip") else {
            return false
        }
        let offset = strip.scrollOffset.x
        let target = floorToScreenPixels(loomView.backingScaleFactor, offset - delta)
        loomView.scroll(strip, byX: target - offset)
        return true
    }

    private func forwardStoryScrollIfTracking(_ event: PlatformInputEvent) -> Bool {
        guard case .moving = item?.storyReveal?.presentation, let forwardListScroll else {
            return false
        }
        forwardListScroll(event)
        return true
    }

    deinit {
        folderDrop?.exit()
        menuProgress?.cancel()
        menuDisposable.dispose()
    }
}
