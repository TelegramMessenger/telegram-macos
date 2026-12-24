import SwiftSignalKit
import TelegramContext
import TelegramCore
import WebAppState

public func webAppPermissionsState(context: any AccountContextProtocol, peerId: EnginePeer.Id) -> Signal<WebAppPermissionsState?, NoError> {
    webAppPermissionsState(engine: context.engine, peerId: peerId)
}

public func updateWebAppPermissionsStateInteractively(context: any AccountContextProtocol, peerId: EnginePeer.Id, _ f: @escaping (WebAppPermissionsState?) -> WebAppPermissionsState?) -> Signal<Never, NoError> {
    updateWebAppPermissionsStateInteractively(postbox: context.account.postbox, peerId: peerId, f)
}
