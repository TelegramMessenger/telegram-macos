import Cocoa
import AppAnalytics
import ChatHistoryModel
import InputDataUI
import Postbox
import TelegramCore
import TGUIKit
import TelegramContext
import TelegramLinks

public func PeerMediaLoomPage<Context: AccountContextProtocol>(context: Context, peerId: PeerId, threadInfo: ThreadInfo? = nil, isBot: Bool, mode: PeerMediaCollectionMode? = nil, analyticsContext: AnalyticsContext? = nil) -> ViewController? {
    makePeerMediaLoomPage(context: context, peerId: peerId, threadInfo: threadInfo, isBot: isBot, mode: mode, analyticsContext: analyticsContext)?.screen
}

public func pushPeerMediaLoomMyStories<Context: AccountContextProtocol>(context: Context) {
    PeerMediaLoomLibrary<Context>.pushMyStories(context: context)
}

func makePeerMediaLoomPage<Context: AccountContextProtocol>(context: Context, peerId: PeerId, threadInfo: ThreadInfo?, isBot: Bool, mode: PeerMediaCollectionMode?, analyticsContext: AnalyticsContext?, isProfileIntended: Bool = false, starGiftsProfile: ProfileGiftsContext? = nil, myStoriesOnly: Bool = false) -> (screen: LoomScreenController, library: PeerMediaLoomLibrary<Context>)? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let library = PeerMediaLoomLibrary(context: context, peerId: peerId, threadInfo: threadInfo, isBot: isBot, mode: mode, analyticsContext: analyticsContext, isProfileIntended: isProfileIntended, starGiftsProfile: starGiftsProfile, myStoriesOnly: myStoriesOnly)
    guard let screen = LoomScreens.make(.bundled(id: PeerMediaLoomLibrary<Context>.screenId, bundle: .module), environment: environment, account: context, title: library.title, libraries: library.make()) as? LoomScreenController else { return nil }
    screen.isBarReal = library.isBarReal
    screen.sectionControllerProvider = { id in library.controller(for: id) }
    screen.sectionPagingEnabled = { [weak library] in library?.allowsPaging == true }
    screen.sectionsBarFactory = { screen in library.makeTabsBar(screen) }
    library.subtitleChanged = { [weak screen] subtitle in
        screen?.setCenterStatus(subtitle)
    }
    library.navigationProvider = { [weak screen] in screen?.navigationController }
    library.screenProvider = { [weak screen] in screen }
    library.bindChrome(to: screen)
    return (screen, library)
}
