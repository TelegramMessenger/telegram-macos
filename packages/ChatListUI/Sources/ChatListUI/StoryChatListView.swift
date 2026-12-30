import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI

final class StoryListChatListRowItem {
    public let context: any AccountContextProtocol
    public let state: EngineStorySubscriptions
    public let isArchive: Bool
    let showsAddStory: Bool
    public let open: (StoryInitialIndex?, Bool, Bool)->Void
    let storyReveal: StoryRevealModel
    public let reveal: ()->Void
    init(context: any AccountContextProtocol, isArchive: Bool, state: EngineStorySubscriptions, showsAddStory: Bool = false, open:@escaping(StoryInitialIndex?, Bool, Bool)->Void, storyReveal: StoryRevealModel, reveal: @escaping()->Void) {
        self.context = context
        self.isArchive = isArchive
        self.showsAddStory = showsAddStory && !isArchive
        self.state = state
        self.open = open
        self.reveal = reveal
        self.storyReveal = storyReveal
    }
    
    var displayedAccountItem: EngineStorySubscriptions.Item? {
        guard !isArchive, let accountItem = state.accountItem, accountItem.storyCount > 0 || showsAddStory else {
            return nil
        }
        return accountItem
    }

    var itemsCount: Int {
        return state.items.count + (displayedAccountItem == nil ? 0 : 1)
    }

    var compactItemsCount: Int {
        if showsAddStory, let accountItem = displayedAccountItem, accountItem.storyCount == 0, !accountItem.hasPending, !state.items.isEmpty {
            return state.items.count
        }
        return itemsCount
    }
    
    var progress: CGFloat { storyReveal.fraction }
    var height: CGFloat { 30 + 36 * progress }
    var navigationHeight: CGFloat { StoryRevealModel.span * progress }

    static func performStoryMenuAction(_ action: String, peer: EnginePeer, context: any AccountContextProtocol) {
        switch action {
        case "newStory":
            AppActions.perform(.featureShowStoryCreator, context, (context.window, nil, nil))
        case "savedStories":
            AppActions.perform(.featurePushMyStories, context)
        case "archivedStories":
            AppActions.perform(.featurePushArchivedStories, context)
        case "openChat":
            context.openChat(.peer(peer.id))
        case "openProfile":
            context.openProfile(peer.id)
        case "stealth":
            openStealthMode(context)
        case "archive", "unarchive":
            let archived = action == "archive"
            context.engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: archived)
            let title = peer._asPeer().compactDisplayTitle
            LoomAppUI.toast(archived ? L.storyList.tooltipArchive(title) : L.storyList.tooltipUnarchive(title), for: context.window)
        default:
            break
        }
    }

    private static func openStealthMode(_ context: any AccountContextProtocol) {
        let state = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.StoryConfigurationState())
            |> deliverOnMainQueue |> take(1)
        func showActive(_ timestamp: Int32) {
            LoomAppUI.toast(L.story.tooltipStealthModeActive(smartTimeleftText(Int(timestamp - context.timestamp))), for: context.window)
        }
        _ = state.start(next: { configuration in
            if let timestamp = configuration.stealthModeState.activeUntilTimestamp {
                showActive(timestamp)
            } else {
                LoomScreens.open("stories.stealthmode", context: context, presentation: .modal, onResult: { result in
                    guard result == .bool(true) else { return }
                    _ = context.engine.messages.enableStoryStealthMode().start()
                    _ = state.start(next: { configuration in
                        if let timestamp = configuration.stealthModeState.activeUntilTimestamp {
                            showActive(timestamp)
                        }
                    })
                })
            }
        })
    }

}
