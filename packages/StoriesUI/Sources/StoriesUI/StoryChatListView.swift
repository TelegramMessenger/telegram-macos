import Foundation
import TGUIKit
import TelegramCore
import SwiftSignalKit
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import LocalAnimations
import FoundationUtils
import InputDataUI
import LoomCore

public final class StoryListChatListRowItem {
    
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
        
        public var initFromEvent: Bool? {
            switch self {
            case let .progress(_, _, initFromEvent):
                return initFromEvent
            default:
                return nil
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
        
        public var isProgress: Bool {
            switch self {
            case .progress:
                return true
            default:
                return false
            }
        }
        
        public static var small: CGFloat {
            return 30
        }
        public static var full: CGFloat {
            return 66
        }
    }
    
    private let _stableId: AnyHashable
    public let context: any AccountContextProtocol
    public let state: EngineStorySubscriptions
    public let isArchive: Bool
    public let showsAddStory: Bool
    public let open: (StoryInitialIndex?, Bool, Bool)->Void
    public let getInterfaceState: ()->InterfaceState
    public let reveal: ()->Void
    public init(stableId: AnyHashable, context: any AccountContextProtocol, isArchive: Bool, state: EngineStorySubscriptions, showsAddStory: Bool = false, open:@escaping(StoryInitialIndex?, Bool, Bool)->Void, getInterfaceState: @escaping()->InterfaceState = { return .revealed }, reveal: @escaping()->Void) {
        self._stableId = stableId
        self.context = context
        self.isArchive = isArchive
        self.showsAddStory = showsAddStory && !isArchive
        self.state = state
        self.open = open
        self.reveal = reveal
        self.getInterfaceState = getInterfaceState
    }
    
    public var displayedAccountItem: EngineStorySubscriptions.Item? {
        guard !isArchive, let accountItem = state.accountItem, accountItem.storyCount > 0 || showsAddStory else {
            return nil
        }
        return accountItem
    }

    public var itemsCount: Int {
        return state.items.count + (displayedAccountItem == nil ? 0 : 1)
    }

    public var compactItemsCount: Int {
        if showsAddStory, let accountItem = displayedAccountItem, accountItem.storyCount == 0, !accountItem.hasPending, !state.items.isEmpty {
            return state.items.count
        }
        return itemsCount
    }
    
    public static var smallSize: NSSize {
        return NSMakeSize(24, 24)
    }
    
    public var stableId: AnyHashable {
        return _stableId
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

    public var accessibilityLabel: String? {
        return L.voiceOver.commonStories
    }

    public func storyMenuItems(peer: EnginePeer) -> Signal<[ContextMenuItem], NoError> {
        let context = self.context
        var items: [ContextMenuItem] = []
        let peerId = peer.id

        let addStealthMode:()->Void = {
            items.append(.init(L.story.controlsMenuStealtMode, handler: {
                let stealthData = context.engine.data.subscribe(
                    TelegramEngine.EngineData.Item.Configuration.StoryConfigurationState()
                ) |> deliverOnMainQueue |> take(1)

                _ = stealthData.start(next: { value in
                    if let timestamp = value.stealthModeState.activeUntilTimestamp {
                        showModalText(for: context.window, text: L.story.tooltipStealthModeActive(smartTimeleftText(Int(timestamp - context.timestamp))))
                    } else {
                        LoomScreens.open(
                            "stories.stealthmode",
                            context: context,
                            presentation: .modal,
                            onResult: { result in
                                guard result == .bool(true) else { return }
                                _ = context.engine.messages.enableStoryStealthMode().start()
                                let stealthData = context.engine.data.subscribe(
                                    TelegramEngine.EngineData.Item.Configuration.StoryConfigurationState()
                                ) |> deliverOnMainQueue |> take(1)

                                _ = stealthData.start(next: { value in
                                    if let timestamp = value.stealthModeState.activeUntilTimestamp {
                                        showModalText(for: context.window, text: L.story.tooltipStealthModeActive(smartTimeleftText(Int(timestamp - context.timestamp))))
                                    }
                                })
                            }
                        )
                    }
                })
            }, itemImage: MenuAnimation.menu_eye_slash.value))
        }

        if context.peerId == peerId {
            items.append(.init(L.storyChatListView.newStory, handler: {
                showStoryCreator(context: context, window: context.window)
            }, itemImage: MenuAnimation.menu_add.value))
        }

        if context.peerId != peerId {
            if !peer.isService {
                let isChannel = peer._asPeer().isChannel
                let title = isChannel ? L.storyList.contextOpenChannel : L.storyList.contextSendMessage

                items.append(.init(title, handler: {
                    AppActions.perform(.storiesNavigateToChat, context, (context.bindings.rootNavigation(), .peer(peerId)))
                }, itemImage: isChannel ? MenuAnimation.menu_channel.value : MenuAnimation.menu_read.value))

                if !isChannel {
                    items.append(.init(L.storyList.contextViewProfile, handler: {
                        AppActions.perform(.storiesPushPeerInfo, context, (context.bindings.rootNavigation(), peerId))
                    }, itemImage: peer._asPeer().isSupergroup ? MenuAnimation.menu_create_group.value : MenuAnimation.menu_open_profile.value))
                }

                addStealthMode()

                let peer = peer._asPeer()
                if peer.storyArchived {
                    items.append(.init(L.storyList.contextUnarchive, handler: {
                        context.engine.peers.updatePeerStoriesHidden(id: peerId, isHidden: false)
                        showModalText(for: context.window, text: L.storyList.tooltipUnarchive(peer.compactDisplayTitle))
                    }, itemImage: MenuAnimation.menu_unarchive.value))
                } else {
                    items.append(.init(L.storyList.contextArchive, handler: {
                        context.engine.peers.updatePeerStoriesHidden(id: peerId, isHidden: true)
                        showModalText(for: context.window, text: L.storyList.tooltipArchive(peer.compactDisplayTitle))
                    }, itemImage: MenuAnimation.menu_archive.value))
                }
            }
        } else {
            items.append(.init(L.storyList.contextSavedStories, handler: {
                AppActions.perform(.storiesPushMyStories, context)
            }, itemImage: MenuAnimation.menu_stories.value))

            items.append(.init(L.storyList.contextArchivedStories, handler: {
                func pushArchive<C: AccountContextProtocol>(_ context: C) {
                    StoryMediaController<C>.push(context: context, peerId: context.peerId, listContext: PeerStoryListContext(account: context.account, peerId: context.peerId, isArchived: true, folderId: nil), standalone: true, isArchived: true)
                }
                pushArchive(context)
            }, itemImage: MenuAnimation.menu_archive.value))
        }

        return .single(items)
    }
}

public enum StoryRevealAxis {
    case horizontal
    case vertical
}
