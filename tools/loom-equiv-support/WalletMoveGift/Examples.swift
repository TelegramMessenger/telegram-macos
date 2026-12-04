import Foundation
import WalletMoveGiftFixture

func walletMoveGiftExamples() -> [ScreenExample] {
    guard #available(macOS 10.15, *) else { return [] }
    return [200, 280, 420].map { width in
        ScreenExample(name: "modal-\(width)", state: moveGiftState(width: CGFloat(width), address: "EQ01234567890123456789"),
                      events: ["primary": [], "cancel": [], "copy": []], presentationFunctions: ["walletMoveGift.path"]) { _ in
            moveGiftLibrary()
        }
    }
}
