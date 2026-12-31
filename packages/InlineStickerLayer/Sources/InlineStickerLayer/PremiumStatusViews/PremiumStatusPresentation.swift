import Foundation
import LoomCore
import LoomApp
import PlatformServices
import TelegramCore
import TelegramTheme

public enum PremiumStatusBadge: String {
    case scam, fake, verified, premium

    public var icon: String { "icon.peer" + rawValue.capitalized }

    public func image(_ color: PlatformColor) -> LoomPixelImage? {
        switch self {
        case .scam: return theme.icons[.scam]
        case .fake: return theme.icons[.fake]
        case .verified: return theme.icons[.verifyDialog]
        case .premium: return theme.chat.premiumBadge(color)
        }
    }
}

struct PremiumStatusPresentation {
    enum Label: String {
        case none = ""
        case scam, fake, verified, emojiStatus, premium

        var localized: String? {
            switch self {
            case .none: return nil
            case .scam: return L.voiceOver.commonScam
            case .fake: return L.voiceOver.commonFake
            case .verified: return L.voiceOver.commonVerified
            case .emojiStatus: return L.voiceOver.commonEmojiStatus
            case .premium: return L.voiceOver.commonPremium
            }
        }
    }

    let shown: Bool
    let smallSize: CGSize
    let bigSize: CGSize
    let badge: PremiumStatusBadge?
    let trust: Label
    let label: Label

    func size(big: Bool) -> CGSize? {
        guard shown else { return nil }
        return big ? bigSize : smallSize
    }

    private init(_ value: Value = .null) {
        func field(_ name: String) -> Value {
            guard case let .record(fields) = value else { return .null }
            return fields[name] ?? .null
        }
        shown = field("shown").isTruthy
        smallSize = CGSize(width: field("smallWidth").asInt ?? 0, height: field("smallHeight").asInt ?? 0)
        bigSize = CGSize(width: field("bigWidth").asInt ?? 0, height: field("bigHeight").asInt ?? 0)
        badge = PremiumStatusBadge(rawValue: field("badge").text)
        trust = Label(rawValue: field("trust").text) ?? .none
        label = Label(rawValue: field("label").text) ?? .none
    }

    static let document = bundledStatusDocument("peer.status.presentation")

    private static let table = LoomDocumentValue(document: { document }, handler: "load", value: "presentations") { presentations in
        (presentations?.asList ?? []).map { Self($0) }
    }

    static func prefetch() {
        table.prefetch()
    }

    static func mask(_ peer: EngineRawPeer, left: Bool) -> Int {
        (peer.isVerified ? 1 : 0) | (peer.isScam ? 2 : 0) | (peer.isFake ? 4 : 0) | (peer.isPremium ? 8 : 0)
            | (peer.emojiStatus == nil ? 0 : 16) | (peer.verificationIconFileId == nil ? 0 : 32) | (left ? 64 : 0)
    }

    static func forPeer(_ peer: EngineRawPeer, left: Bool) -> Self {
        let mask = mask(peer, left: left)
        let presentations = table.value
        return presentations.indices.contains(mask) ? presentations[mask] : Self()
    }
}
