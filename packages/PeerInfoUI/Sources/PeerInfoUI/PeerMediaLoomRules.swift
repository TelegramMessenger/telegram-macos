import Foundation
import InputDataUI
import LoomCore
import PeerInfoRules
import SwiftSignalKit
import TelegramCore
import TelegramLinks
import LoomUI; import Colors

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
        (page as? LoomScreenController)?.host(AnyObject.self) as? any PeerInfoStoryMediaController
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
    let background = rowTheme.backgroundColor.sRGB
    return .record([
        "background": .list([background.redComponent, background.greenComponent, background.blueComponent].map { .double(Double($0)) }),
        "foreground": .string(PeerInfoLoomRowsItem.hex(rowTheme.textColor)),
        "secondary": .string(PeerInfoLoomRowsItem.hex(rowTheme.grayTextColor)),
    ])
}

func peerMediaProfileReadiness(peerView: Signal<Bool, NoError>, pageData: Signal<Bool, NoError>, tabsLoaded: Signal<Bool, NoError>) -> Signal<Bool, NoError> {
    combineLatest(queue: .mainQueue(), peerView |> take(1), pageData |> map { _ in true }, tabsLoaded) |> map { peerViewReady, dataReady, loaded in
        peerViewReady && dataReady && loaded
    }
}

let peerMediaNavigation = PeerMediaNavigation<PeerMediaCollectionMode> { PeerInfoStructure.resolve($0, $1, document: "peer.info.media-navigation") }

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
