import Foundation
import Localization

enum L {
    enum voiceOver {
        static var commonEmojiStatus: String { Localization.translate(key: "VoiceOver.Common.EmojiStatus", hash: 0xbb016e1bdd2c47c5) }
        static var commonFake: String { Localization.translate(key: "VoiceOver.Common.Fake", hash: 0x1d72907b93380dbe) }
        static var commonPremium: String { Localization.translate(key: "VoiceOver.Common.Premium", hash: 0xb11f449bea9e2d52) }
        static var commonScam: String { Localization.translate(key: "VoiceOver.Common.Scam", hash: 0x0e8f5f6ef6cde2f2) }
        static var commonStars: String { Localization.translate(key: "VoiceOver.Common.Stars", hash: 0xc152b814d0e17735) }
        static var commonVerified: String { Localization.translate(key: "VoiceOver.Common.Verified", hash: 0x6c71a8face0662fb) }
    }
}
