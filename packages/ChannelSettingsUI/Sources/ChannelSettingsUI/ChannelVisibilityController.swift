import AppAnalytics
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext

public func ChannelVisibilityController(context: any AccountContextProtocol, peerId: PeerId, isChannel: Bool, isNew: Bool = false, linksManager: AnyObject? = nil) -> (controller: ViewController, onComplete: Signal<PeerId?, NoError>)? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = ChannelVisibilityLoomLibrary.make(context: context, peerId: peerId, isChannel: isChannel, isNew: isNew, linksManager: linksManager)
    let analytics = ChannelVisibilityLoomLibrary.analytics(isNew: isNew, isChannel: isChannel)
    guard let controller = LoomScreens.make(.bundled(id: "channel.visibility", bundle: .module), environment: environment, account: context, title: ChannelVisibilityLoomLibrary.title(isChannel: isChannel), libraries: screen.libraries, images: screen.images, meta: ["analytics": .string(analytics.screen)]) else { return nil }
    controller.analyticsPeer = analytics.peer
    return (controller, screen.completion)
}
