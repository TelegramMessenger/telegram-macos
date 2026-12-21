import SwiftSignalKit
import AppAnalytics
import ChatHistoryModel
import InputDataUI
import Postbox
import TelegramCore
import LoomAppKit
import TelegramContext
import TelegramLinks

public func PeerMediaLoomPage<Context: AccountContextProtocol>(context: Context, peerId: PeerId, threadInfo: ThreadInfo? = nil, isBot: Bool, mode: PeerMediaCollectionMode? = nil, analyticsContext: AnalyticsContext? = nil) -> LoomScreenHost? {
    makePeerMediaLoomPage(context: context, peerId: peerId, threadInfo: threadInfo, isBot: isBot, mode: mode, analyticsContext: analyticsContext)?.screen
}

public func savedMediaDirectory<Context: AccountContextProtocol>(context: Context) -> (counts: Signal<[Int32: Int32], NoError>, open: (Int32) -> Void)? {
    guard let sources = PeerInfoUIHooks.shared.profileMedia?(context, context.peerId, false, false) else { return nil }
    return (taggedMediaCounts(sources, context.peerId, nil, true), { id in
        if let page = makePeerMediaLoomPage(context: context, peerId: context.peerId, threadInfo: nil, isBot: false, mode: nil, analyticsContext: nil, directory: (id, nil))?.screen {
            LoomScreens.open(page, in: context.bindings.rootNavigation())
        }
    })
}

public func pushPeerMediaLoomMyStories<Context: AccountContextProtocol>(context: Context) {
    PeerMediaPages<Context>.pushMyStories(context: context)
}

func makePeerMediaLoomPage<Context: AccountContextProtocol>(context: Context, peerId: PeerId, threadInfo: ThreadInfo?, isBot: Bool, mode: PeerMediaCollectionMode?, analyticsContext: AnalyticsContext?, isProfileIntended: Bool = false, starGiftsProfile: ProfileGiftsContext? = nil, myStoriesOnly: Bool = false, directory: (id: Int32, profile: PeerMediaPages<Context>?)? = nil) -> (screen: LoomScreenController, library: PeerMediaPages<Context>)? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    guard let library = PeerMediaPages(context: context, peerId: peerId, threadInfo: threadInfo, isBot: isBot, mode: mode, analyticsContext: analyticsContext, isProfileIntended: isProfileIntended, starGiftsProfile: starGiftsProfile, myStoriesOnly: myStoriesOnly, directory: directory) else { return nil }
    let directoryId = directory.map { Int($0.id) }
    guard let screen = LoomScreens.make(.bundled(id: PeerMediaPages<Context>.screenId, bundle: .module), environment: environment, account: context, state: ["session": .string(library.connect()), "directoryId": directoryId.map { .int($0) } ?? .null]) as? LoomScreenController else { return nil }
    screen.onPublish = library.perform
    screen.isBarReal = library.isBarReal
    screen.sectionControllerProvider = { [weak screen] id in
        let child = library.controller(for: id)
        if directoryId == 2 || directoryId == 6 { screen?.sizingSection = child as? LoomScreenController }
        return child
    }
    screen.sectionsBarFactory = { screen in library.makeTabsBar(screen, directoryId: directoryId) }
    library.subtitleChanged = { [weak screen] in screen?.barStatus = $0 }
    library.navigationProvider = { [weak screen] in screen?.navigationController }
    library.screenProvider = { [weak screen] in screen }
    library.bindChrome(to: screen)
    return (screen, library)
}
