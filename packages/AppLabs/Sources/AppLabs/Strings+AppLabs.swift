import Foundation
import Localization

enum L {
    enum aiAssistant {
        static func safetyControllerFolders(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.SafetyController.Folders_other", pluralHashes: .init(zeroHolder: 0x6acd336f9c891d6a, zero: 0x342c463659dcb2df, one: 0xa5627641228827b7, two: 0xf8cd7d23d25399f6, few: 0x7adde7dc376091c0, many: 0xfe699a255113a316, other: 0x4711688f3565cfd2), [p1]) }
    }

    enum passcode {
        static var strengthEstimateNormal: String { Localization.translate(key: "Passcode.StrengthEstimate.Normal", hash: 0x868dfe9c49fad2c6) }
        static var strengthEstimateStrong: String { Localization.translate(key: "Passcode.StrengthEstimate.Strong", hash: 0x485bc307a0ee1769) }
        static var strengthEstimateWeak: String { Localization.translate(key: "Passcode.StrengthEstimate.Weak", hash: 0x96f64b6cea21496a) }
    }
}
