import Postbox
import Foundation
import TelegramContext
import TelegramCore

public enum StoriesLoomScreens {
    public static func register() {
        AppActions.register(.featurePreloadStoryMedia) { context, info in
            preloadStoryMedia(context: context, info: info)
        }
        AppActions.register(.featureShowStoryCreator) { context, input in
            showStoryCreator(context: context, window: input.0, source: input.1, sender: input.2)
        }
        AppActions.register(.featurePushMyStories) { context, _ in
            AppActions.perform(.storiesPushMyStories, context)
        }
        AppActions.register(.featurePushArchivedStories) { context, _ in
            StoryMediaSession.push(context: context, peerId: context.peerId, standalone: true, isArchived: true)
        }
    }
}
