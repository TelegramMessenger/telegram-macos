import AppKit
import Foundation
import LocalAnimations
import Localization
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramLinks
import TGUIKit

protocol PeerMediaMyStoriesPage: AnyObject {
    func profileMenuItems(select: @escaping () -> Void) -> [ContextMenuItem]
    func toggleSelection()
    func openArchive()
    func escapeKeyAction() -> KeyHandlerResult
}

enum PeerMediaMyStories {
    static let screenId = "peerinfo.media"
    static let mode: PeerMediaCollectionMode = .stories
    static let menuButtonIds = ["more", "select"]
    static var title: String { L.storyMedia.titleMyStories }

    static func totalCount(from context: StoryListContext) -> Signal<Int, NoError> {
        context.state |> map { $0.totalCount } |> distinctUntilChanged
    }

    static func subtitle(count: Int) -> String? {
        count > 0 ? L.chatList.archiveStoryCount(count).lowercased() : nil
    }

    static func showsTabs(myStoriesOnly: Bool) -> Bool {
        !myStoriesOnly
    }

    static func page(in controllers: [PeerMediaCollectionMode: ViewController]) -> PeerMediaMyStoriesPage? {
        controllers[mode] as? PeerMediaMyStoriesPage
    }

    static func toggleSelection(in controllers: [PeerMediaCollectionMode: ViewController]) {
        page(in: controllers)?.toggleSelection()
    }

    static func menu(for page: PeerMediaMyStoriesPage) -> ContextMenu {
        let menu = ContextMenu(betterInside: true)
        let items = page.profileMenuItems(select: { [weak page] in page?.toggleSelection() })
        for item in items {
            menu.addItem(item)
        }
        menu.addItem(ContextSeparatorItem())
        menu.addItem(ContextMenuItem(L.storyMedia.contextArchive, handler: { [weak page] in
            page?.openArchive()
        }, itemImage: MenuAnimation.menu_archive.value))
        return menu
    }

    enum EscapeOutcome: Equatable {
        case handled
        case pass
    }

    static func escapeOutcome(_ childResult: KeyHandlerResult?) -> EscapeOutcome {
        childResult == .invoked ? .handled : .pass
    }

    final class Marker {
        var isMyStories = false
    }

    static func isCurrentPage(screenId: String?, screenAccount: AnyObject?, account: AnyObject, marker: @autoclosure () -> Marker) -> Bool {
        screenId == self.screenId && screenAccount === account && marker().isMyStories
    }

    enum Destination<Page> {
        case current
        case loom(Page)
        case unavailable
    }

    static func destination<Page>(isShowingMyStories: @autoclosure () -> Bool, makeLoomPage: () -> Page?) -> Destination<Page> {
        if isShowingMyStories() { return .current }
        return makeLoomPage().map(Destination.loom) ?? .unavailable
    }
}

func peerMediaNavigation<Navigation>(_ local: Navigation?, fallback: () -> Navigation) -> Navigation {
    local ?? fallback()
}

func peerMediaIsBarReal(isOwnPeer: Bool, isProfileIntended: Bool) -> Bool {
    isOwnPeer && !isProfileIntended
}

let peerMediaTabKeyCode: UInt16 = 48

func peerMediaTabResult(modifierFlags: NSEvent.ModifierFlags, searching: Bool) -> KeyHandlerResult {
    guard !modifierFlags.contains(.control) else { return .rejected }
    return searching ? .invokeNext : .invoked
}

enum PeerMediaSearchKind: Equatable {
    case none
    case members
    case page
}

func peerMediaSearchKind(_ mode: PeerMediaCollectionMode?) -> PeerMediaSearchKind {
    switch mode {
    case .members?:
        return .members
    case .photoOrVideo?, .gifs?, .file?, .webpage?, .music?, .voice?, .savedMessages?, .saved?:
        return .page
    default:
        return .none
    }
}

func peerMediaSupportsMessageSelection(_ mode: PeerMediaCollectionMode?) -> Bool {
    switch mode {
    case .photoOrVideo?, .gifs?, .file?, .webpage?, .music?, .voice?:
        return true
    default:
        return false
    }
}

func peerMediaDirectEditItem(_ items: [ContextMenuItem], supportsEditing: Bool) -> ContextMenuItem? {
    guard supportsEditing else { return nil }
    let actions = items.filter { !$0.isSeparatorItem }
    guard actions.count == 1, let item = actions.first, item.title == L.chat.contextEdit1,
          item.isEnabled, item.handler != nil, item.submenu == nil else { return nil }
    return item
}

func peerMediaSelectionSurface(inProfile: Bool, rowTheme: PeerInfoRowTheme?) -> Value {
    guard inProfile, let rowTheme else { return .null }
    return .record([
        "background": PeerInfoLoomActionsRecord.tint(rowTheme.backgroundColor),
        "foreground": .string(PeerInfoLoomRowsItem.hex(rowTheme.textColor)),
        "secondary": .string(PeerInfoLoomRowsItem.hex(rowTheme.grayTextColor)),
    ])
}

func peerMediaBasicActions<Item>(_ items: [Item], selectedCount: Int, canDelete: (Item) -> Bool, canForward: (Item) -> Bool) -> (delete: Bool, forward: Bool) {
    var delete = selectedCount > 0
    var forward = selectedCount > 0
    for item in items {
        if !canDelete(item) {
            delete = false
        }
        if !canForward(item) {
            forward = false
        }
    }
    return (delete, forward)
}

func peerMediaMainTab(index: Int, tabs: [PeerMediaCollectionMode], isOwnPeer: Bool, canEditGroupInfo: Bool) -> TelegramProfileTab? {
    guard index != 0, tabs.indices.contains(index), isOwnPeer || canEditGroupInfo else { return nil }
    return tabs[index].profileTab
}

func peerMediaProfileHasArchive(isProfileIntended: Bool, isOwnPeer: Bool, isThread: Bool) -> Bool {
    isProfileIntended && isOwnPeer && !isThread
}

struct PeerMediaProfilePageLayout {
    static let cornerRadius: CGFloat = 20
    let headerOverflow: CGFloat?
    let tabsHeight: CGFloat

    var topInset: CGFloat {
        headerOverflow.map { $0 + tabsHeight } ?? 0
    }

    func maskTop(scrollOffset: CGFloat, blurEnabled: Bool) -> CGFloat? {
        guard headerOverflow != nil else { return nil }
        let minimumTop = blurEnabled ? -Self.cornerRadius : topInset
        return max(minimumTop, -scrollOffset)
    }
}

struct PeerMediaProfileHeaderEdge {
    static let fadeHeight: CGFloat = 60
    static let gradientAlpha: CGFloat = 0
    let frame: NSRect
    let blur: EdgeEffectView.Blur?
    let opacity: CGFloat

    init?(pageFrame: NSRect, headerOverflow: CGFloat?, pinned: Bool, blurEnabled: Bool) {
        guard let headerOverflow else { return nil }
        frame = NSRect(x: pageFrame.minX, y: -headerOverflow, width: pageFrame.width, height: headerOverflow + 68)
        blur = blurEnabled ? EdgeEffectView.Blur(rect: frame, edgeSize: Self.fadeHeight) : nil
        opacity = pinned ? 1 : 0
    }
}

func peerMediaVisibleTabModes(_ tabs: [(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool)]) -> [PeerMediaCollectionMode] {
    tabs.filter { $0.exists }.map { $0.tag }
}

func peerMediaNextLikelyTab(after mode: PeerMediaCollectionMode, in tabs: [PeerMediaCollectionMode]) -> PeerMediaCollectionMode? {
    guard let index = tabs.firstIndex(of: mode) else { return nil }
    let before = tabs.indices.contains(index - 1) ? tabs[index - 1] : nil
    let after = tabs.indices.contains(index + 1) ? tabs[index + 1] : nil
    if mode == .file, before == .photoOrVideo { return before }
    return after ?? before
}

func peerMediaProfileHasGifts(namespace: PeerId.Namespace, isBot: Bool) -> Bool {
    !isBot && (namespace == Namespaces.Peer.CloudUser || namespace == Namespaces.Peer.CloudChannel)
}

func peerMediaProfileGiftsPage(isEligible: Bool, makeGifts: () -> ViewController?) -> ViewController {
    if isEligible, let page = makeGifts() { return page }
    let placeholder = ViewController()
    placeholder.readyOnce()
    return placeholder
}

func peerMediaProfileReadiness(peerView: Signal<Bool, NoError>, pageData: Signal<Bool, NoError>, tabsLoaded: Signal<Bool, NoError>) -> Signal<Bool, NoError> {
    combineLatest(queue: .mainQueue(), peerView |> take(1), pageData |> map { _ in true }, tabsLoaded) |> map { peerViewReady, dataReady, loaded in
        peerViewReady && dataReady && loaded
    }
}

func peerMediaProfileReadyMode(requested: PeerMediaCollectionMode?, initial: PeerMediaCollectionMode?, fallback: PeerMediaCollectionMode?, available: [PeerMediaCollectionMode]) -> PeerMediaCollectionMode? {
    if let requested { return fallback ?? requested }
    return initial ?? available.first
}

func peerMediaProfileSectionIsUserChoice(currentIds: [String]?, appliedIds: [String]?) -> Bool {
    currentIds == appliedIds
}

func peerMediaProfileFallback(from mode: PeerMediaCollectionMode?, available: [PeerMediaCollectionMode]) -> PeerMediaCollectionMode? {
    guard let mode else { return available.first }
    let order: [PeerMediaCollectionMode] = [.savedMessages, .members, .stories, .archiveStories, .photoOrVideo, .saved, .file, .webpage, .music, .voice, .gifs, .polls, .commonGroups, .similarChannels, .similarBots, .gifts]
    guard let index = order.firstIndex(of: mode) else { return available.last }
    return order[...index].reversed().first(where: available.contains) ?? available.last
}

func peerMediaProfileMode(_ requested: PeerMediaCollectionMode, loaded: Bool, available: [PeerMediaCollectionMode]) -> (selected: PeerMediaCollectionMode?, pending: PeerMediaCollectionMode?) {
    guard loaded else { return (nil, requested) }
    if available.contains(requested) { return (requested, nil) }
    return (peerMediaProfileFallback(from: requested, available: available), requested)
}

func peerMediaProfileReselect(_ requested: PeerMediaCollectionMode, shown: PeerMediaCollectionMode?, clickedTab: Bool, hasTable: Bool) -> (animated: Bool, updated: Bool)? {
    guard requested == shown, !clickedTab || hasTable else { return nil }
    return (true, clickedTab)
}

enum PeerMediaSubtitleSource: Equatable {
    case memberStatus
    case counter(String)
    case unchanged
}

func peerMediaSubtitleSource(mode: PeerMediaCollectionMode, count: Int?, isBot: Bool, inProfile: Bool) -> PeerMediaSubtitleSource {
    if inProfile, mode == .members { return .memberStatus }
    guard let count, let text = peerMediaCounterText(mode, count: count, isBot: isBot) else { return .unchanged }
    return .counter(text)
}

enum PeerMediaProfileEscape: Equatable {
    case clearSelection
    case storyPage
    case pass
}

func peerMediaProfileEscape(selecting: Bool, showingStoryPage: Bool) -> PeerMediaProfileEscape {
    if selecting { return .clearSelection }
    return showingStoryPage ? .storyPage : .pass
}

func peerMediaProfileCanHide(searching: Bool, selecting: Bool, mode: PeerMediaCollectionMode?, mediaIsAtTop: Bool) -> Bool {
    !searching && !selecting && (mode != .photoOrVideo || mediaIsAtTop)
}

func peerMediaProfilePageChange(from previous: PeerMediaCollectionMode?, to mode: PeerMediaCollectionMode?, tabs: [PeerMediaCollectionMode]) -> (animated: Bool, updated: Bool) {
    guard let previous, let mode, previous != mode else { return (false, false) }
    return (true, tabs.contains(previous))
}

func peerMediaProfileUsesRecentOnlineCount(memberCount: Int32?) -> Bool {
    (memberCount ?? 0) > 200
}

func peerMediaGiftIconFile(_ gift: ProfileGiftsContext.State.StarGift) -> TelegramMediaFile? {
    switch gift.gift {
    case let .generic(gift):
        return gift.file
    case let .unique(gift):
        for attribute in gift.attributes {
            if case let .model(_, file, _, _) = attribute {
                return file
            }
        }
        return nil
    }
}

struct PeerMediaPendingTab: Equatable {
    let mode: PeerMediaCollectionMode
    let until: Double
}

func peerMediaInitialTab(_ pending: PeerMediaPendingTab?, now: Double, loaded: Bool, modes: [PeerMediaCollectionMode]) -> (initial: PeerMediaCollectionMode?, pending: PeerMediaPendingTab?) {
    guard let pending else { return (nil, nil) }
    guard loaded else { return (pending.mode, pending) }
    if now > pending.until {
        return (nil, nil)
    }
    if modes.contains(pending.mode) {
        return (pending.mode, nil)
    }
    return (nil, pending)
}
