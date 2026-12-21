import CoreGraphics
import Foundation
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramLinks
import LoomAppKit; import Colors

public protocol PeerMediaMyStoriesPage: AnyObject {
    func profileMenuItems(select: @escaping () -> Void) -> [ContextMenuItem]
    func toggleSelection()
    func openArchive()
    func escapeKeyAction() -> KeyHandlerResult
}

enum PeerMediaMyStories {
    static let screenId = "peerinfo.media"
    static let mode: PeerMediaCollectionMode = .stories
    static let menuButtonIds = ["more", "select"]

    static func totalCount(from context: StoryListContext) -> Signal<Int, NoError> {
        context.state |> map { $0.totalCount } |> distinctUntilChanged
    }

    static func binding(_ page: LoomScreenHost?) -> (any PeerInfoStoryMediaController)? {
        let object: AnyObject? = (page as? LoomScreenController)?.hostObject("stories.media.grid")
        return object as? any PeerInfoStoryMediaController
    }

    static func page(in controllers: [PeerMediaCollectionMode: LoomScreenHost]) -> PeerMediaMyStoriesPage? {
        binding(controllers[mode]) ?? (controllers[mode] as? PeerMediaMyStoriesPage)
    }

    static func menu(for page: PeerMediaMyStoriesPage) -> LoomMenuHost {
        let items = LoomMenuHost.items("peer.info.actions.menu", bundle: .module, data: .null, handler: "stories", custom: { _ in
            page.profileMenuItems(select: { [weak page] in page?.toggleSelection() })
        }) { [weak page] id in
            if id.asString == "archive" { page?.openArchive() }
        }
        return LoomMenuHost.menu(items, betterInside: true)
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

func peerMediaSelectionSurface(inProfile: Bool, rowTheme: PeerInfoRowTheme?) -> Value {
    guard inProfile, let rowTheme else { return .null }
    let background = rowTheme.backgroundColor.usingColorSpace(.sRGB) ?? rowTheme.backgroundColor
    return .record([
        "background": .list([background.redComponent, background.greenComponent, background.blueComponent].map { .double(Double($0)) }),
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

func peerMediaProfileHasArchive(isProfileIntended: Bool, isOwnPeer: Bool, isThread: Bool) -> Bool {
    isProfileIntended && isOwnPeer && !isThread
}

struct PeerMediaProfilePageLayout {
    static var cornerRadius: CGFloat { CGFloat(LoomSkinHost.tokens["profileCardRadius"] ?? 20) }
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

func peerMediaVisibleTabModes(_ tabs: [(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool)]) -> [PeerMediaCollectionMode] {
    tabs.filter { $0.exists }.map { $0.tag }
}

func peerMediaProfileHasGifts(namespace: PeerId.Namespace, isBot: Bool) -> Bool {
    !isBot && (namespace == Namespaces.Peer.CloudUser || namespace == Namespaces.Peer.CloudChannel)
}

func peerMediaProfileGiftsPage(isEligible: Bool, makeGifts: () -> LoomScreenHost?) -> LoomScreenHost {
    if isEligible, let page = makeGifts() { return page }
    let placeholder = LoomScreenHost()
    placeholder.readyOnce()
    return placeholder
}

func peerMediaProfileReadiness(peerView: Signal<Bool, NoError>, pageData: Signal<Bool, NoError>, tabsLoaded: Signal<Bool, NoError>) -> Signal<Bool, NoError> {
    combineLatest(queue: .mainQueue(), peerView |> take(1), pageData |> map { _ in true }, tabsLoaded) |> map { peerViewReady, dataReady, loaded in
        peerViewReady && dataReady && loaded
    }
}

private extension PeerMediaCollectionMode {
    var loomMode: Value { .int(Int(rawValue)) }

    init?(loomMode: Value?) {
        guard let number = loomMode?.asInt, let raw = Int32(exactly: number) else { return nil }
        self.init(rawValue: raw)
    }
}

private func peerMediaNavigation(_ event: String, _ input: LoomRecord) -> Value {
    PeerInfoStructure.resolve(event, .record(input), document: "peer.info.media-navigation")
}

func peerMediaProfileMode(_ requested: PeerMediaCollectionMode, loaded: Bool, available: [PeerMediaCollectionMode]) -> (selected: PeerMediaCollectionMode?, pending: PeerMediaCollectionMode?) {
    guard case let .record(plan) = peerMediaNavigation("request", [
        "requested": requested.loomMode, "loaded": .bool(loaded), "ids": .list(available.map(\.loomMode)),
    ]) else { return (nil, requested) }
    return (PeerMediaCollectionMode(loomMode: plan["selected"]), PeerMediaCollectionMode(loomMode: plan["pending"]))
}

func peerMediaProfileReselect(_ requested: PeerMediaCollectionMode, shown: PeerMediaCollectionMode?, clickedTab: Bool, hasTable: Bool) -> (animated: Bool, updated: Bool)? {
    guard case let .record(plan) = peerMediaNavigation("reselect", [
        "requested": requested.loomMode, "shown": shown?.loomMode ?? .null,
        "clicked": .bool(clickedTab), "hasTable": .bool(hasTable),
    ]) else { return nil }
    return (plan["animated"] == .bool(true), plan["updated"] == .bool(true))
}

enum PeerMediaProfileEscape: Equatable {
    case clearSelection
    case storyPage
    case pass
}

func peerMediaProfileEscape(selecting: Bool, showingStoryPage: Bool) -> PeerMediaProfileEscape {
    switch peerMediaNavigation("escape", ["selecting": .bool(selecting), "story": .bool(showingStoryPage)]).asString {
    case "clearSelection": return .clearSelection
    case "storyPage": return .storyPage
    default: return .pass
    }
}

func peerMediaProfileCanHide(searching: Bool, selecting: Bool, mode: PeerMediaCollectionMode?, mediaIsAtTop: Bool) -> Bool {
    !searching && !selecting && (mode != .photoOrVideo || mediaIsAtTop)
}

func peerMediaProfilePageChange(from previous: PeerMediaCollectionMode?, to mode: PeerMediaCollectionMode?, tabs: [PeerMediaCollectionMode]) -> (animated: Bool, updated: Bool) {
    guard case let .record(plan) = peerMediaNavigation("changePage", [
        "previous": previous?.loomMode ?? .null, "next": mode?.loomMode ?? .null, "ids": .list(tabs.map(\.loomMode)),
    ]) else { return (false, false) }
    return (plan["animated"] == .bool(true), plan["updated"] == .bool(true))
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

func peerMediaObserveTabs(opening: PeerMediaPendingTab?, observedAt: Double, loaded: Bool, modes: [PeerMediaCollectionMode],
                          requested: PeerMediaCollectionMode?, initial: PeerMediaCollectionMode?) -> (opening: PeerMediaPendingTab?, ready: PeerMediaCollectionMode?) {
    let request: Value = opening.map { .record(["id": $0.mode.loomMode, "deadline": .double($0.until)]) } ?? .null
    guard case let .record(plan) = peerMediaNavigation("observe", [
        "opening": request, "observedAt": .double(observedAt), "loaded": .bool(loaded), "ids": .list(modes.map(\.loomMode)),
        "requested": requested?.loomMode ?? .null, "initial": initial?.loomMode ?? .null,
    ]) else { return (opening, nil) }
    return (plan["keepOpening"] == .bool(true) ? opening : nil, PeerMediaCollectionMode(loomMode: plan["ready"]))
}
