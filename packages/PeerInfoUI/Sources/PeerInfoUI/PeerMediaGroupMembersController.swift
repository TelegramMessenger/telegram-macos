import AppAnalytics
import InputDataUI
import LoomCore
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
    let data = PeerMediaGroupMembersLoomLibrary.make(
        context: context, peerId: peerId, editing: editing, profileTheme: profileTheme, analyticsContext: analyticsContext
    )
    let screen = LoomScreens.make(
        .bundled(id: "peerinfo.groupmembers", bundle: .module),
        environment: environment, account: context, libraries: data.libraries, media: data.media, images: data.images
    ) as? LoomScreenController
    screen?.observe("visible", data.observeVisible)
    screen?.onScroll = { [weak screen] offset, height in
        guard let screen else { return }
        screen.handle("viewportChanged", [.double(offset), .double(height), .double(screen.pageInsets.top)])
    }
    return screen
}
