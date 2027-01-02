import PlatformServices
import TelegramRust

public struct WidgetInputTrust {
    public enum Verdict: Equatable {
        case deliver
        case deliverUntrusted
        case drop
    }

    public static let window: Double = 1

    private static let stateSize = 35
    private static let emptyTime = (-Double.infinity).bitPattern

    private var state: [UInt8] = WidgetRustRule.words([emptyTime, emptyTime, emptyTime, emptyTime]) + [0, 0xFF, 0]

    public init() {}

    public mutating func receive(_ kind: WidgetRemoteInput.Kind, now: Double) {
        _ = WidgetRustRule.step(.inputTrustStep, &state, [UInt64(kind.rawValue), now.bitPattern])
    }

    public mutating func receiveKeys(now: Double) {
        _ = WidgetRustRule.step(.inputTrustStep, &state, [7, now.bitPattern])
    }

    public mutating func grantMenu(now: Double) {
        _ = WidgetRustRule.step(.inputTrustStep, &state, [8, now.bitPattern])
    }

    public mutating func revokeMenuGrant() {
        _ = WidgetRustRule.step(.inputTrustStep, &state, [9, 0])
    }

    public func allowsMenu(now: Double) -> Bool {
        WidgetRustRule.check(.inputTrustAllowsMenu, state + WidgetRustRule.words([now.bitPattern]))
    }

    public mutating func admit(type: String?, eventType: String?, trusted: Bool, now: Double) -> Verdict {
        let kindBytes = type.flatMap { $0.utf8.count <= 16 ? Array($0.utf8) : nil } ?? []
        let eventBytes = eventType.flatMap { $0.utf8.count <= 16 ? Array($0.utf8) : nil } ?? []
        let input: [UInt8] = [state, [trusted ? 1 : 0], WidgetRustRule.words([now.bitPattern]), [UInt8(kindBytes.count)], kindBytes, eventBytes].flatMap { $0 }
        guard let out = WidgetRustRule.call(.inputTrustAdmit, input, Self.stateSize + 1) else { return .drop }
        var r = TelegramRustReader(out)
        r.offset = Self.stateSize
        guard let raw = r.u8(), r.offset == out.count else { return .drop }
        state = Array(out.prefix(Self.stateSize))
        return raw == 0 ? .deliver : raw == 1 ? .deliverUntrusted : .drop
    }
}
