import LoomCore
import WalletCollectibleFixture

func walletCollectibleExamples() -> [ScreenExample] {
    CollectibleExample.allCases.map { example in
        ScreenExample(name: example.rawValue, events: ["menuPicked": ["copyLink"], "runTransfer": [], "runSell": [], "topUpConfirmed": []],
                      presentationFunctions: ["walletCollectible.table", "walletCollectible.caption", "walletCollectible.actionMetrics", "walletCollectible.headerText"],
                      makeLibrary: { _ in example.library() })
    }
}
