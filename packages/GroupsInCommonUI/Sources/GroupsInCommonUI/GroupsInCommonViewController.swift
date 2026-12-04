import AppAnalytics
import InputDataUI
import LoomCore
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext

public func GroupsInCommonViewController(context: any AccountContextProtocol, peerId: PeerId, standalone: Bool = false, profileColors: Signal<GroupsInCommonColors?, NoError> = .single(nil), analyticsContext: AnalyticsContext? = nil) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let (libraries, images, origin) = GroupsInCommonLoomLibrary.make(context: context, peerId: peerId, standalone: standalone, profileColors: profileColors, analyticsContext: analyticsContext)
    return makeGroupsInCommonScreen(context: context, environment: environment, standalone: standalone, libraries: libraries, images: images, origin: origin)
}

func makeGroupsInCommonScreen(context: any AccountContextProtocol, environment: LoomUIEnvironment, standalone: Bool, libraries: LoomLibraries, images: LoomPeerAvatars, origin: AnalyticsContext? = nil) -> ViewController? {
    let controller = LoomScreens.make(
        .bundled(id: "profile.groupsincommon", bundle: .module),
        environment: environment,
        account: context,
        title: standalone ? nil : "",
        state: ["standalone": .bool(standalone)],
        libraries: libraries,
        images: images
    )
    return GroupsInCommonLoomLibrary.configure(controller, standalone: standalone, origin: origin)
}
