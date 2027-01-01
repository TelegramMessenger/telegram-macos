import FeatureNavigation
import AppAnalytics
import ChatCore
import TelegramCore
import SwiftSignalKit
import TelegramTheme
import LoomApp
import InputDataUI

final class PeerMediaTab: LoomBoundLibrary {
    private var configuration: LoomScreenConfiguration?

    static func profileColors(_ arguments: LoomScreenArguments) -> Signal<ProfileColors?, NoError> {
        arguments.native("colors") ?? .single(nil)
    }

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer(), let origin: AnalyticsContext = arguments.native("analytics"), let interaction: ChatInteraction = arguments.native("interaction") else { return nil }
        let theme = Self.profileColors(arguments), embedded = arguments.native("embedded") ?? false
        if let tags: EngineMessage.Tags = arguments.native("tags") {
            if arguments.id == "peermedia.photos" {
                configuration = PeerMediaPhotosHistory(context, peerId, arguments.native("thread"), tags, interaction, embedded, theme, origin).configuration()
            } else {
                configuration = PeerMediaListSource(context, peerId, arguments.native("thread"), tags, interaction, embedded, theme, origin).configuration()
            }
        }
        if configuration == nil { return nil }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        if let configuration { screen.adopt(configuration) }
        configuration = nil
    }
}
