import InputDataUI
import LoomUI
import TelegramContext
import TelegramCore
import TGUIKit

public func ChannelEventLogLoomController(_ context: any AccountContextProtocol, peer: EnginePeer) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let feature = ChannelEventLogLoomLibrary.make(context: context, peer: peer)
    guard let screen = LoomScreens.make(.bundled(id: "channel.eventlog", bundle: .module), environment: environment, account: context, state: feature.state, libraries: feature.libraries, media: feature.media, mediaMeasure: feature.rows.measure as? LoomNativeControlMeasure) as? LoomScreenController else { return nil }
    screen.centerBarFactory = { screen in ChannelEventLogLoomLibrary.titleBar(screen, context: context, peer: peer) }
    return screen
}
