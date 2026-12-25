import AppAnalytics
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils
import SwiftSignalKit

public enum StoryModalController<Context: AccountContextProtocol> {
    public static func ShowSingleStory(context: Context, storyId: StoryId, initialId: StoryInitialIndex?, readGlobally: Bool = true, emptyCallback: (() -> Void)? = nil, analyticsContext: AnalyticsContext? = nil, waiting: ((Signal<Never, NoError>) -> Signal<Never, NoError>)? = nil) {
        StoryViewerLoomLibrary.showSingleStory(context: context, storyId: storyId, initialId: initialId, readGlobally: readGlobally, emptyCallback: emptyCallback, analyticsContext: analyticsContext, waiting: waiting)
    }
}
