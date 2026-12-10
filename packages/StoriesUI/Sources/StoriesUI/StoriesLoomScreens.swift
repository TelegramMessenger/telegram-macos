import AppAnalytics
import Cocoa
import FeatureNavigation
import InputDataUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

public enum StoriesLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("stories.stealthmode", bundle: .module) { context, _ in
            StoryStealthModeLoomLibrary.make(context: context)
        }
        AppActions.register(.featurePreloadStoryMedia) { context, info in
            preloadStoryMedia(context: context, info: info)
        }
        AppActions.register(.featureShowStoryCreator) { context, input in
            showStoryCreator(context: context, window: input.0, source: input.1)
        }
        AppActions.register(.featureMakeStoryFoundListController) { context, input in
            StoryFoundListController(context: context, source: input.0, presentation: input.1, existingsContext: input.2, analyticsContext: input.3)
        }
        AppActions.register(.featurePushMyStories) { context, _ in
            AppActions.perform(.storiesPushMyStories, context)
        }
        AppActions.register(.featurePushArchivedStories) { context, _ in
            func pushArchive<C: AccountContextProtocol>(_ context: C) {
                StoryMediaController<C>.push(context: context, peerId: context.peerId, listContext: PeerStoryListContext(account: context.account, peerId: context.peerId, isArchived: true, folderId: nil), standalone: true, isArchived: true)
            }
            pushArchive(context)
        }
    }
}
