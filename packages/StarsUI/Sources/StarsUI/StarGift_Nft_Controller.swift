import Cocoa
import InputDataUI
import InputView
import LoomUI
import Postbox
import TelegramCore
import TelegramContext
import TGUIKit

public func StarGift_Nft_Controller(
    context: (any AccountContextProtocol),
    gift: StarGift,
    source: StarGiftNftSource,
    transaction: StarsContext.State.Transaction? = nil,
    purpose: Star_TransactionPurpose? = nil,
    giftsContext: ProfileGiftsContext? = nil,
    resaleContext: ResaleGiftsContext? = nil,
    pinnedInfo: GiftPinnedInfo? = nil,
    toPeerId: PeerId? = nil,
    acceptsOnchainGift: Bool = false,
    onPurchase: ((ProfileGiftsContext.State.StarGift) -> Void)? = nil,
    disableCycling: Bool = false
) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let configuration = StarGiftNftLoomLibrary.make(
        context: context,
        gift: gift,
        source: source,
        transaction: transaction,
        purpose: purpose,
        giftsContext: giftsContext,
        resaleContext: resaleContext,
        pinnedInfo: pinnedInfo,
        toPeerId: toPeerId,
        acceptsOnchainGift: acceptsOnchainGift,
        onPurchase: onPurchase,
        disableCycling: disableCycling,
        paletteIdentity: { environment.context.theme.identity }
    )
    let controller = LoomScreens.make(
        .bundled(id: "stars.gift.nft", bundle: .module),
        environment: environment,
        account: context,
        libraries: configuration.libraries,
        media: configuration.media,
        layers: configuration.layers,
        images: configuration.images,
        hostTextRegistry: configuration.hostTextRegistry,
        meta: configuration.metadata,
        onClose: configuration.onClose
    ) as? LoomModalController
    controller?.onAppear = { [refreshHeader = configuration.refreshHeader] _ in refreshHeader() }
    return controller
}

public func profileGiftQuickLookController(
    context: any AccountContextProtocol,
    peer: EnginePeer,
    unique: StarGift.UniqueGift,
    gift: ProfileGiftsContext.State.StarGift,
    giftsContext: ProfileGiftsContext?
) -> ModalViewController? {
    StarGift_Nft_Controller(
        context: context,
        gift: gift.gift,
        source: .quickLook(peer, unique),
        purpose: profileGiftQuickLookPurpose(gift, unique: unique),
        giftsContext: giftsContext,
        pinnedInfo: gift.reference.flatMap { .init(pinnedInfo: gift.pinnedToTop, reference: $0) }
    )
}

func profileGiftQuickLookPurpose(_ gift: ProfileGiftsContext.State.StarGift, unique: StarGift.UniqueGift) -> Star_TransactionPurpose {
    .starGift(
        gift: gift.gift,
        convertStars: gift.convertStars,
        text: gift.text,
        entities: gift.entities,
        nameHidden: gift.nameHidden,
        savedToProfile: gift.savedToProfile,
        converted: false,
        fromProfile: true,
        upgraded: false,
        prepaidUpgradeHash: gift.prepaidUpgradeHash,
        transferStars: gift.transferStars,
        canExportDate: gift.canExportDate,
        reference: gift.reference,
        sender: gift.fromPeer,
        saverId: nil,
        canTransferDate: gift.canTransferDate,
        canResaleDate: gift.canResaleDate,
        dropOriginalDetailsStars: gift.dropOriginalDetailsStars,
        canUpgrade: gift.canUpgrade,
        number: gift.number,
        isRefunded: gift.isRefunded,
        canCraftAt: gift.canCraftAt,
        craftChancePermille: unique.craftChancePermille,
        upgradeStars: gift.upgradeStars
    )
}

public func StarGift_Sell_Controller(
    context: (any AccountContextProtocol),
    resellPrice: [CurrencyAmount]?,
    defaultCurrency: CurrencyAmount.Currency,
    gift: StarGift.UniqueGift,
    callback: @escaping (CurrencyAmount) -> Void
) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let configuration = StarGiftSellLoomLibrary.make(
        context: context,
        resellPrice: resellPrice,
        defaultCurrency: defaultCurrency,
        gift: gift,
        callback: callback
    )
    return LoomScreens.make(
        .bundled(id: "stars.gift.sell", bundle: .module),
        environment: environment,
        account: context,
        state: configuration.initialState,
        libraries: configuration.libraries,
        layers: configuration.layers,
        onResult: configuration.onResult
    ) as? ModalViewController
}

public func StarGift_AddMessage_Controller(
    context: (any AccountContextProtocol),
    gift: StarGift.UniqueGift,
    toPeer: EnginePeer,
    initialText: Updated_ChatTextInputState = .init(),
    isPublic: Bool = false,
    send: @escaping (Updated_ChatTextInputState, Bool) -> Void
) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let configuration = StarGiftAddMessageLoomLibrary.make(
        context: context,
        gift: gift,
        toPeer: toPeer,
        initialText: initialText,
        isPublic: isPublic,
        send: send
    )
    return LoomScreens.make(
        .bundled(id: "stars.gift.add_message", bundle: .module),
        environment: environment,
        account: context,
        state: configuration.initialState,
        libraries: configuration.libraries,
        media: configuration.media,
        layers: configuration.layers,
        images: configuration.images,
        hostTextRegistry: configuration.hostTextRegistry,
        onResult: configuration.onResult
    ) as? ModalViewController
}
