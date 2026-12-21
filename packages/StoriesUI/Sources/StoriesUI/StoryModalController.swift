import AppAnalytics
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils
import SwiftSignalKit

public enum StoryModalController<Context: AccountContextProtocol> {
    public static func ShowStories(context: Context, isHidden: Bool, initialId: StoryInitialIndex?, singlePeer: Bool = false, analyticsContext: AnalyticsContext? = nil) {
        StoryViewerLoomLibrary.showStories(context: context, isHidden: isHidden, initialId: initialId, singlePeer: singlePeer, analyticsContext: analyticsContext)
    }

    public static func ShowSingleStory(context: Context, storyId: StoryId, initialId: StoryInitialIndex?, readGlobally: Bool = true, emptyCallback: (() -> Void)? = nil, analyticsContext: AnalyticsContext? = nil, waiting: ((Signal<Never, NoError>) -> Signal<Never, NoError>)? = nil) {
        StoryViewerLoomLibrary.showSingleStory(context: context, storyId: storyId, initialId: initialId, readGlobally: readGlobally, emptyCallback: emptyCallback, analyticsContext: analyticsContext, waiting: waiting)
    }

    public static func ShowListStory(context: Context, listContext: StoryListContext, peerId: PeerId, initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext? = nil) {
        StoryViewerLoomLibrary.showListStory(context: context, listContext: listContext, peerId: peerId, initialId: initialId, analyticsContext: analyticsContext)
    }
}
