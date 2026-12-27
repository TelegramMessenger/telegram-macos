import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    public func publicChannelsAtLimit() -> Signal<[EnginePeer], NoError> {
        engine.peers.channelAddressNameAssignmentAvailability(peerId: nil) |> mapToSignal { [engine, hooks] result in
            guard case .addressNameLimitReached = result else { return .single([]) }
            return combineLatest(engine.peers.adminedPublicChannels(), hooks.visibility) |> map { list, visibility in list.map(\.peer).filter { visibility.isVisible($0.id) } }
        }
    }
}
