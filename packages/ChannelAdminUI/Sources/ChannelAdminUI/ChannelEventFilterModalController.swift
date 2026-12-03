import InputDataUI
import TelegramContext
import TelegramCore
import TGUIKit

func ChannelEventFilterModalController(context: any AccountContextProtocol, isChannel: Bool, admins: [RenderedChannelParticipant], state: ChannelEventFilterState = ChannelEventFilterState(), updated: @escaping (ChannelEventFilterState) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let feature = ChannelEventFilterLoomLibrary.make(context: context, isChannel: isChannel, admins: admins)
    return LoomScreens.make(.bundled(id: "channel.eventfilter", bundle: .module), environment: ChannelEventFilterLoomLibrary.environment(environment), account: context, state: state.loomState, libraries: feature.libraries, images: feature.images, onResult: { value in
        ChannelEventFilterLoomLibrary.result(value, isChannel: isChannel, updated: updated)
    }) as? ModalViewController
}
