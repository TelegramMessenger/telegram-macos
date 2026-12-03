import AppAnalytics
import InputDataUI
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public func StoryFoundListController(context: any AccountContextProtocol, source: SearchStoryListContext.Source, presentation: TelegramPresentationTheme, existingsContext: SearchStoryListContext? = nil, analyticsContext: AnalyticsContext? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let feature = StoryFoundListLoomLibrary.make(context: context, source: source, presentation: presentation, existingContext: existingsContext, analyticsContext: analyticsContext)
    return LoomScreens.make(.bundled(id: "stories.search_results", bundle: .module),
                            environment: StoriesHooks.shared.loomEnvironment?(presentation) ?? environment,
                            account: context, title: feature.title, state: feature.state,
                            libraries: feature.libraries, media: feature.media, images: feature.images, modal: feature.modal) as? ModalViewController
}
