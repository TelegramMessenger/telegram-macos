import Foundation
import TelegramCore
import SwiftSignalKit
import Postbox
import TelegramContext
import TelegramUtils
import InputDataUI

final class StoryListChatListRowItem {
    
    public enum InterfaceState : Equatable {
        
        public enum From {
            case concealed
            case revealed
        }
        
        case revealed
        case concealed
        case empty
        case progress(CGFloat, From, Bool)
        
        public var height: CGFloat {
            switch self {
            case .revealed:
                return 66
            case .concealed:
                return 30
            case .empty:
                return 0
            case let .progress(progress, _, _):
                return 30 + 36 * progress
            }
        }
        
        public var navigationHeight: CGFloat {
            return InterfaceState.revealed.height * self.progress + (9 * self.progress)
        }
        public var progress: CGFloat {
            switch self {
            case .revealed:
                return 1.0
            case .concealed:
                return 0.0
            case .empty:
                return 0.0
            case let .progress(progress, _, _):
                return progress
            }
        }
    }
    
    public let context: any AccountContextProtocol
    public let state: EngineStorySubscriptions
    public let isArchive: Bool
    let showsAddStory: Bool
    public let open: (StoryInitialIndex?, Bool, Bool)->Void
    let getInterfaceState: ()->InterfaceState
    public let reveal: ()->Void
    init(context: any AccountContextProtocol, isArchive: Bool, state: EngineStorySubscriptions, showsAddStory: Bool = false, open:@escaping(StoryInitialIndex?, Bool, Bool)->Void, getInterfaceState: @escaping()->InterfaceState = { return .revealed }, reveal: @escaping()->Void) {
        self.context = context
        self.isArchive = isArchive
        self.showsAddStory = showsAddStory && !isArchive
        self.state = state
        self.open = open
        self.reveal = reveal
        self.getInterfaceState = getInterfaceState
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
    
    public var height: CGFloat {
        return getInterfaceState().height
    }
    
    public var progress: CGFloat {
        return getInterfaceState().progress
    }
    
    public var navigationHeight: CGFloat {
        return getInterfaceState().navigationHeight
    }

    static func performStoryMenuAction(_ action: String, peer: EnginePeer, context: any AccountContextProtocol) {
        switch action {
        case "newStory":
            AppActions.perform(.featureShowStoryCreator, context, (context.window, nil))
        case "savedStories":
            AppActions.perform(.featurePushMyStories, context)
        case "archivedStories":
            AppActions.perform(.featurePushArchivedStories, context)
        case "openChat":
            AppActions.perform(.chatListNavigateToChat, context, (context.bindings.rootNavigation(), .peer(peer.id), nil, nil, false, true, nil, false))
        case "openProfile":
            AppActions.perform(.chatListPushPeerInfo, context, (context.bindings.rootNavigation(), peer.id))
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

enum StoryRevealAxis {
    case horizontal
    case vertical
}
