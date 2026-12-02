import InputDataUI
import LoomCore
import Postbox
import TelegramContext

public func CommunityViewController(_ context: any AccountContextProtocol, communityId: PeerId, canAddChats: Bool, title: String? = nil) -> LoomModalController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = CommunityViewLoomLibrary.make(context: context, communityId: communityId)
    let modal = LoomScreens.make(.bundled(id: "community.view", bundle: .module), environment: environment, account: context,
                                 title: title, state: ["canAddChats": .bool(canAddChats)], libraries: config.libraries, images: config.images,
                                 meta: canAddChats ? [:] : ["button": .null]) as? LoomModalController
    return modal
}
