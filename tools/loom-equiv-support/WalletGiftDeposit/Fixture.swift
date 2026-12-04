import LoomCore
import SwiftSignalKit

public func giftDepositFixture(_ fee: Int64?) -> LoomLibraries {
    walletGiftDepositLoomLibrary(networkFee: .single(fee))
}
