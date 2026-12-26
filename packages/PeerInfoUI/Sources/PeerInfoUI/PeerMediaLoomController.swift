import TelegramEngineBackend
import SwiftSignalKit
import AppAnalytics
import ChatHistoryModel
import InputDataUI
import LoomCore
import Postbox
import TelegramCore
import TelegramContext
import TelegramLinks

public func savedMediaDirectory<Context: AccountContextProtocol>(context: Context) -> (counts: Signal<[Int32: Int32], NoError>, open: (Int32) -> Void)? {
    guard let sources = (context as? any LoomAppDataAccountProviding)?.loomAppData.profileMediaSources(peer: context.peerId, bot: false, archive: false) else { return nil }
    return (taggedMediaCounts(sources, context.peerId, nil, true), { id in
        LoomScreens.open("peerinfo.media", context: context, state: ["peerId": .int(Int(context.peerId.toInt64())), "directoryId": .int(Int(id))], presentation: .push)
    })
}

func pushPeerMediaLoomMyStories<Context: AccountContextProtocol>(context: Context) {
    PeerMediaPages<Context>.pushMyStories(context: context)
}

final class PeerMediaHost: LoomBoundLibrary {
    private let pages: LoomScreenLibrary

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let pages = Self.pages(context, arguments) else { return nil }
        self.pages = pages
    }

    func bind(_ screen: inout LoomScreenConfiguration) { pages.bind(&screen) }
    func attach(_ screen: LoomScreenController) { pages.attach(screen) }

    private static func pages<Context: AccountContextProtocol>(_ context: Context, _ args: LoomScreenArguments) -> LoomScreenLibrary? {
        let parent: PeerMediaPages<Context>? = args.native("parent")
        return args.peer().flatMap { PeerMediaPages(context: context, peerId: $0,
            threadInfo: args.native("thread"), isBot: args.state["isBot"] == true, mode: args.native("mode"), analyticsContext: args.native("analytics"),
            isProfileIntended: args.state["profile"] == true, starGiftsProfile: args.native("gifts"), myStoriesOnly: args.state["myStoriesOnly"] == true,
            directory: args.state["directoryId"]?.asInt.flatMap(Int32.init(exactly:)).map { ($0, parent) }) }
    }
}

extension PeerMediaPages: LoomScreenLibrary {
    func bind(_ screen: inout LoomScreenConfiguration) { screen.state["session"] = .string(connect()) }

    func attach(_ screen: LoomScreenController) {
        let directoryId = directory.map { Int($0.id) }
        _ = screen.hostObject("peerinfo.media") { self }
        screen.onPublish = { [weak self] in self?.perform($0) }
        screen.isBarReal = isBarReal
        screen.sectionControllerProvider = { [weak self, weak screen] id in
            let child = self?.controller(for: id)
            if directoryId == 2 || directoryId == 6 { screen?.sizingSection = child as? LoomScreenController }
            return child
        }
        screen.sectionsBarFactory = { [self] screen in makeTabsBar(screen, directoryId: directoryId) }
        subtitleChanged = { [weak screen] in screen?.barStatus = $0 }
        navigationProvider = { [weak screen] in screen?.navigationController }
        screenProvider = { [weak screen] in screen }
        bindChrome(to: screen)
    }
}
