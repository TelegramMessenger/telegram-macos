import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI

extension ChatListStoriesStrip {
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
