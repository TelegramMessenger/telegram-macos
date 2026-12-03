import Foundation
import Postbox
import TelegramCore
import TelegramContext
import InputDataUI
import TGUIKit

public struct AffiliateProgram : Equatable {
    public struct Connected : Equatable {
        public var url: String
        public var revenue: Int64
        public var participants: Int64
        public init(url: String, revenue: Int64, participants: Int64) {
            self.url = url
            self.revenue = revenue
            self.participants = participants
        }
    }
    public var peer: EnginePeer
    public var commission: Int32
    public var commission2: Int32
    public var duration: Int32
    public var date: Int32
    public var revenue: StarsAmount
    public var connected: Connected?
    public init(peer: EnginePeer, commission: Int32, commission2: Int32, duration: Int32, date: Int32, revenue: StarsAmount, connected: Connected? = nil) {
        self.peer = peer
        self.commission = commission
        self.commission2 = commission2
        self.duration = duration
        self.date = date
        self.revenue = revenue
        self.connected = connected
    }
}

extension AffiliateProgram {
    public init(_ starRefProgram: TelegramStarRefProgram, peer: EnginePeer) {
        self.init(peer: peer, commission: starRefProgram.commissionPermille, commission2: 0, duration: starRefProgram.durationMonths ?? .max, date: 0, revenue: starRefProgram.dailyRevenuePerUser ?? .zero)
    }
    public init(_ program: EngineSuggestedStarRefBotsContext.Item) {
        self.init(peer: program.peer, commission: program.program.commissionPermille, commission2: 0, duration: program.program.durationMonths ?? .max, date: 0, revenue: program.program.dailyRevenuePerUser ?? .zero)
    }
}

public func Affiliate_ProgramPreview(context: any AccountContextProtocol, peerId: PeerId, program: AffiliateProgram, joined: @escaping (AffiliateProgram) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = AffiliateProgramLoomLibrary.make(context: context, peerId: peerId, program: program, joined: joined)
    return LoomScreens.make(
        .bundled(id: "affiliate.program", bundle: .module),
        environment: environment,
        account: context,
        libraries: screen.libraries,
        images: screen.images
    ) as? ModalViewController
}
