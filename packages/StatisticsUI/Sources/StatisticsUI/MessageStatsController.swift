import TGUIKit
import TelegramCore
import Postbox
import InputDataUI
import TelegramContext
import AppAnalytics

public protocol PostStats {
    var interactionsGraph: StatsGraph { get }
    var interactionsGraphDelta: Int64 { get }
    var reactionsGraph: StatsGraph { get }
}

extension MessageStats: PostStats {}
extension StoryStats: PostStats {}

public enum MessageStatsSubject {
    case messageId(MessageId)
    case story(EngineStoryItem, EnginePeer)
}

public func MessageStatsController(_ context: any AccountContextProtocol, subject: MessageStatsSubject, analyticsContext: AnalyticsContext? = nil) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = MessageStatsLoomLibrary.make(context: context, subject: subject, analyticsContext: analyticsContext)
    return LoomScreens.make(.bundled(id: "statistics.message", bundle: .module), environment: environment, account: context, title: screen.title, state: screen.state, libraries: screen.libraries, layers: screen.layers, images: screen.images, meta: screen.meta)
}
