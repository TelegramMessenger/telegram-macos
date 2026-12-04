import LoomCore
import WalletTransactionFixture

func walletTransactionExamples() -> [ScreenExample] {
    let rows: [Value] = [
        .record(["id": "a", "label": "Status", "value": "hidden", "loading": true, "badge": "New", "secondary": "fiat"]),
        .record(["id": "b", "label": "Fee", "value": "0", "action": "?", "actionKind": "feeInfo"]),
        .record(["id": "c", "label": "", "value": "value", "action": "ßend", "actionKind": "named"]),
        .record(["id": "d", "label": "Date", "value": ""]),
        .record(["id": "e", "label": "", "value": ""]),
        .record(["id": "f", "label": "", "value": "", "loading": true, "action": "!"]),
        .record(["id": "g", "label": "Address", "value": "EQ012345678901234567890123456789", "address": true, "action": "Send"]),
    ]
    let geometry = [false, true].flatMap { receipt in
        [[], rows].enumerated().map { index, rows in
            ScreenExample(name: "details-\(index)-receipt-\(receipt)", functions: [
                "walletTransaction.state": .record(["ready": true, "contentWidth": 360, "detailsRows": .list(rows),
                                                     "usesGiftReceipt": .bool(receipt), "primaryButtonTitle": "OK", "headerTitle": "Title"]),
                "walletDetails.scrambleIntro": .record(["phase": ""]), "walletHero.artwork": .null, "walletIntro.state": .record(["phase": ""]), "time.frame": 0,
           ], presentationFunctions: ["walletDetails.table"]) { _ in transactionLayoutFixture() }
        }
    }
    return geometry + (0..<48).map { index in
        ScreenExample(name: "transaction-\(index)", functions: [
            "walletTransaction.state": transactionExample(index),
            "walletDetails.scrambleIntro": .record(["phase": ""]), "walletHero.artwork": .null,
            "walletIntro.state": .record(["phase": ""]), "time.frame": 0,
        ], presentationFunctions: ["walletDetails.table", "walletDetails.hero"], observedSlots: ["primaryButton", "headerTitle"]) { _ in transactionLayoutFixture() }
    }
}
