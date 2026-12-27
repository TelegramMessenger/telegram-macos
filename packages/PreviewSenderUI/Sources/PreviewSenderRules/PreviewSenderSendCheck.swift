import LoomCore

public enum PreviewSenderArchiveState { case waiting, packing, ready, failed, tooLarge }

public struct PreviewSenderSendCheck {
    public enum SlowMode { case active, locked }

    public enum Refusal: Equatable {
        case preparing, slowMode, captionInSlowMode, archive(Int, PreviewSenderArchiveState), banned(String, items: [Int?], boosts: Int32?)

        public var answer: [Value] {
            switch self {
            case .preparing: return ["sourceInvalid", ""]
            case .archive(_, .failed): return ["archiveFailed", ""]
            case .archive(_, .tooLarge): return ["archiveTooLarge", ""]
            case .slowMode, .archive: return ["blocked", ""]
            case .captionInSlowMode: return ["slowModeMultiple", ""]
            case let .banned(text, _, boosts): return boosts.map { ["boostNeeded", .string(String($0))] } ?? ["permissionError", .string(text)]
            }
        }
    }

    private let count: Int, takesCaption: Bool, slowMode: SlowMode?, typedLength: Int
    public let sendsTextApart: Bool

    public init(count: Int, firstTakesCaption: Bool, isCollage: Bool, slowMode: SlowMode?, typedLength: Int, hasText: Bool) {
        (self.count, self.slowMode, self.typedLength) = (count, slowMode, typedLength)
        takesCaption = count == 1 ? firstTakesCaption : isCollage && count > 0
        sendsTextApart = !takesCaption && !isCollage && count > 0 && hasText
    }

    public func refusal(isReady: Bool, boosts: Int32?, archive: (Int) -> PreviewSenderArchiveState, ban: (_ item: Int?, _ boosts: Int32?) -> String?) -> Refusal? {
        guard isReady else { return .preparing }
        if slowMode == .locked { return .slowMode }
        if slowMode != nil, !takesCaption || count > 10, typedLength > 0 { return .captionInSlowMode }
        let archives = (0 ..< count).map(archive)
        if let item = archives.firstIndex(where: { $0 == .failed || $0 == .tooLarge }) ?? archives.firstIndex(of: .waiting) { return .archive(item, archives[item]) }
        var bans: [(item: Int?, text: String)] = []
        for item in 0 ..< count {
            if let text = ban(item, nil) { bans.append((item, text)) }
        }
        if sendsTextApart, let text = ban(nil, nil) { bans.insert((nil, text), at: 0) }
        guard let first = bans.first else { return nil }
        let enough = boosts.flatMap { boosts in boosts > 0 && bans.allSatisfy { ban($0.item, boosts) == nil } ? boosts : nil }
        return .banned(first.text, items: bans.map(\.item), boosts: enough)
    }

    public func payment(price: Int64?, balance: Int64?, commentParts: Int = 1) -> (messages: Int, stars: Int, isCovered: Bool)? {
        let messages = count + (sendsTextApart ? commentParts : 0)
        guard messages > 0, let price else { return nil }
        let stars = Int(price * Int64(messages))
        return (messages, stars, balance.map { $0 >= stars } ?? true)
    }
}
