import InputDataUI
import Localization
import LoomCore
import TelegramContext
import TelegramCore
import TGUIKit

public enum PremiumShowStatusSource: Equatable {
    case status
    case read

    public var title: String {
        self == .read ? L.premium.showStatusShowYourReadDate : L.premium.showStatusShowYourLastSeen
    }
}

public func PremiumShowStatusController(context: any AccountContextProtocol, peer: EnginePeer, source: PremiumShowStatusSource) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(
        .bundled(id: "premium.privacy_upsell", bundle: .module),
        environment: environment,
        account: context,
        title: source.title,
        state: ["readTime": .bool(source == .read), "peerName": .string(peer._asPeer().compactDisplayTitle)],
        libraries: PremiumShowStatusLoomLibrary.make(context: context)
    ) as? ModalViewController
}
