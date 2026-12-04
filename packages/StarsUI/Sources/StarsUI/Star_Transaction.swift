import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import InputDataUI

public func Star_TransactionScreen(
    context: (any AccountContextProtocol),
    fromPeerId: PeerId,
    peer: EnginePeer?,
    transaction: StarsContext.State.Transaction,
    purpose: Star_TransactionPurpose = .payment,
    reference: StarGiftReference? = nil,
    profileContext: ProfileGiftsContext? = nil,
    currency: CurrencyAmount.Currency = .stars,
    transactionUpdates: Signal<StarsContext.State.Transaction, NoError>? = nil,
    giftMenuItems: (() -> [ContextMenuItem])? = nil
) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = StarTransactionLoomLibrary.make(
        context: context,
        fromPeerId: fromPeerId,
        peer: peer,
        transaction: transaction,
        purpose: purpose,
        reference: reference,
        profileContext: profileContext,
        currency: currency,
        transactionUpdates: transactionUpdates,
        giftMenuItems: giftMenuItems
    )
    return LoomScreens.make(
        .bundled(id: "stars.transaction", bundle: .module),
        environment: environment,
        account: context,
        libraries: config.libraries,
        media: config.media,
        layers: config.layers,
        images: config.images,
        hostTextRegistry: config.hostTextRegistry,
        aboveNativesInScrolls: true,
        meta: config.meta
    ) as? ModalViewController
}
