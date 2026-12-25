import StarsUI
import TelegramCore
import TelegramEngineBackend
import XCTest

final class StarsBackendConformancesTests: XCTestCase {
    private func requireResaleAssets<T: LoomResaleAssets>(_: T.Type) -> Bool {
        (T.self as Any.Type) is any LoomResaleAssets.Type
    }

    private func requireGiftDetails<T: LoomGiftDetails>(_: T.Type) -> Bool {
        (T.self as Any.Type) is any LoomGiftDetails.Type
    }

    private func requireBillingHost<T: LoomBillingHost>(_: T.Type) -> Bool {
        (T.self as Any.Type) is any LoomBillingHost.Type
    }

    private func requireReceivedGift<T: LoomReceivedGift>(_: T.Type) -> Bool {
        (T.self as Any.Type) is any LoomReceivedGift.Type
    }

    private func requireStarReceipt<T: LoomStarReceipt>(_: T.Type) -> Bool {
        (T.self as Any.Type) is any LoomStarReceipt.Type
    }

    private func requireGiftAlbumHost<T: LoomGiftAlbumHost>(_: T.Type) -> Bool {
        (T.self as Any.Type) is any LoomGiftAlbumHost.Type
    }

    private func requireGiftOrder<T: LoomGiftOrder>(_: T.Type) -> Bool {
        (T.self as Any.Type) is any LoomGiftOrder.Type
    }

    private func requirePaymentHost<T: LoomPaymentHost>(_: T.Type) -> Bool {
        (T.self as Any.Type) is any LoomPaymentHost.Type
    }

    func testStarsHostTypesConformToEngineBackendProtocols() {
        XCTAssertTrue(requireResaleAssets(GiftResaleAssets.self))
        XCTAssertTrue(requireGiftDetails(GiftPresentation.self))
        XCTAssertTrue(requireBillingHost(StarsScreenContext.self))
        XCTAssertTrue(requireReceivedGift(Star_TransactionPurpose.GiftDetails.self))
        XCTAssertTrue(requireStarReceipt(StarReceipt.self))
        XCTAssertTrue(requireGiftAlbumHost(GiftAlbumAssets.self))
        XCTAssertTrue(requireGiftOrder(GiftOrder.self))
        XCTAssertTrue(requirePaymentHost(PaymentSheet.self))

        let unique = StarGift.UniqueGift(
            id: 1, giftId: 2, title: "Calendar", number: 3, slug: "Calendar-3",
            owner: nil, attributes: [], availability: .init(issued: 1, total: 10),
            giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
            valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [],
            themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil
        )
        let purpose = Star_TransactionPurpose.starGift(
            gift: .unique(unique), convertStars: nil, text: "hi", entities: nil,
            nameHidden: false, savedToProfile: true, converted: false, fromProfile: false,
            upgraded: true, prepaidUpgradeHash: nil, transferStars: nil, canExportDate: nil,
            reference: nil, sender: nil, saverId: nil, canTransferDate: nil, canResaleDate: nil,
            dropOriginalDetailsStars: nil, canUpgrade: false, number: 3, isRefunded: false,
            canCraftAt: nil, craftChancePermille: nil, upgradeStars: nil
        )
        guard case let .starGift(details) = purpose else { return XCTFail("expected starGift") }
        let erased: Any = details
        let received = erased as? any LoomReceivedGift
        XCTAssertEqual(received?.giftTitle, "Calendar")
        XCTAssertEqual(received?.text, "hi")
        XCTAssertEqual(received?.savedToProfile, true)
    }
}
