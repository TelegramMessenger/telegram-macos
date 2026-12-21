import AppAnalytics
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext

func PeerMediaGroupMembersController<Context: AccountContextProtocol>(
    context: Context,
    peerId: PeerId,
    editing: Signal<Bool, NoError>,
    profileTheme: Signal<PeerInfoRowTheme?, NoError>,
    analyticsContext: AnalyticsContext
) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
    let list = ProfileMemberList(context: context, peerId: peerId, origin: origin, editing: editing, colors: profileTheme)
    guard let source = PeerInfoUIHooks.shared.members?(context, list) else { return nil }
    list.close = source.close
    let screen = LoomScreens.make(.bundled(id: "peerinfo.groupmembers", bundle: .module), environment: environment,
        account: context, state: ["source": .string(source.key)], images: list.images, onClose: source.close) as? LoomScreenController
    screen?.onPublish = { [weak screen] in list.present($0, screen: screen) }
    screen?.onScroll = { [weak screen] offset, height in
        guard let screen else { return }
        screen.handle("viewportChanged", [.double(offset), .double(height), .double(screen.pageInsets.top)])
    }
    return screen
}
