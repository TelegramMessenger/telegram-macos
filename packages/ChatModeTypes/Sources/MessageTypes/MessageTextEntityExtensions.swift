import TelegramCore
import TelegramRust

public extension MessageTextEntity {
    func intersectsOrAdjacent(with attribute: MessageTextEntity) -> Bool {
        return self.range.upperBound >= attribute.range.lowerBound && self.range.lowerBound <= attribute.range.upperBound
    }
    
    func isSameAttribute(_ rhs: MessageTextEntity) -> Bool {
        switch self.type {
        case .BlockQuote, .CustomEmoji:
            return false
        default:
            return self.type == rhs.type
        }
    }

    mutating func merge(with attribute: MessageTextEntity) {
        let newStart = min(self.range.lowerBound, attribute.range.lowerBound)
        let newEnd = max(self.range.upperBound, attribute.range.upperBound)
        self.range = newStart..<newEnd
    }
    
    var weight: Int {
        switch self.type {
        case .Unknown: return 0
        case .Mention: return 1
        case .Hashtag: return 2
        case .BotCommand: return 3
        case .Url: return 4
        case .Email: return 5
        case .Bold: return 6
        case .Italic: return 7
        case .TextUrl: return 10
        case .TextMention: return 11
        case .PhoneNumber: return 12
        case .Strikethrough: return 13
        case .Underline: return 15
        case .BankCard: return 16
        case .Spoiler: return 17
        case .CustomEmoji: return 18
        case .Custom: return 19
        case .Code: return 20
        case .Pre: return 21
        case .BlockQuote: return 22
        case .FormattedDate: return 23
        case .TonAddress: return 24
        }
    }
}

private func payloadRanks<T: Hashable & Comparable>(_ values: [T]) -> [T: Int64] {
    Dictionary(uniqueKeysWithValues: Set(values).sorted().enumerated().map { ($0.element, Int64($0.offset + 1)) })
}

private func precedes(_ lhs: MessageTextEntity, _ rhs: MessageTextEntity) -> Bool {
    let left = lhs.weight, right = rhs.weight
    if left != right { return left < right }
    switch (lhs.type, rhs.type) {
    case (.Pre(nil), .Pre(.some)): return true
    case (.Pre(.some), .Pre(nil)): return false
    case let (.Pre(a?), .Pre(b?)) where a != b: return a < b
    case let (.TextUrl(a), .TextUrl(b)) where a != b: return a < b
    case let (.TextMention(a), .TextMention(b)) where a != b: return a < b
    case let (.Custom(a), .Custom(b)) where a != b: return a < b
    case let (.FormattedDate(f, a), .FormattedDate(g, b)):
        if a != b { return a < b }
        let first = f?.rawValue ?? -1, second = g?.rawValue ?? -1
        if first != second { return first < second }
    default: break
    }
    return (lhs.range.lowerBound, lhs.range.upperBound) < (rhs.range.lowerBound, rhs.range.upperBound)
}

private func orderedMessageAttributes(_ attributes: [MessageTextEntity]) -> [MessageTextEntity] {
    guard attributes.count > 32 else { return attributes.sorted(by: precedes) }
    let pre = payloadRanks(attributes.compactMap { if case let .Pre(language?) = $0.type { return language }; return nil })
    let urls = payloadRanks(attributes.compactMap { if case let .TextUrl(url) = $0.type { return url }; return nil })
    let mentions = payloadRanks(attributes.compactMap { if case let .TextMention(peer) = $0.type { return peer }; return nil })
    var input = [Int64]()
    input.reserveCapacity(5 * attributes.count)
    for attribute in attributes {
        let first: Int64, second: Int64
        switch attribute.type {
        case let .Pre(language): first = language.map { pre[$0]! } ?? 0; second = 0
        case let .TextUrl(url): first = urls[url]!; second = 0
        case let .TextMention(peer): first = mentions[peer]!; second = 0
        case let .Custom(kind): first = Int64(kind); second = 0
        case let .FormattedDate(format, date): first = Int64(date); second = Int64(format?.rawValue ?? -1)
        default: first = 0; second = 0
        }
        input.append(Int64(attribute.weight)); input.append(first); input.append(second)
        input.append(Int64(attribute.range.lowerBound)); input.append(Int64(attribute.range.upperBound))
    }
    var order = [Int64](repeating: 0, count: attributes.count)
    let status = telegram_message_entity_order(0, input, input.count * 8, &order, order.count * 8)
    guard status == TELEGRAM_RUST_DONE else { return attributes.sorted(by: precedes) }
    return order.map { attributes[Int($0)] }
}

public func concatMessageAttributes(_ attributes: [MessageTextEntity]) -> [MessageTextEntity] {
    guard attributes.count > 1 else { return attributes }
    let sortedAttributes = orderedMessageAttributes(attributes)
    var mergedAttributes = [MessageTextEntity]()
    mergedAttributes.reserveCapacity(sortedAttributes.count)

    var currentAttribute = sortedAttributes[0]

    for attribute in sortedAttributes.dropFirst() {
        if currentAttribute.isSameAttribute(attribute) && currentAttribute.intersectsOrAdjacent(with: attribute) {
            currentAttribute.merge(with: attribute)
        } else {
            mergedAttributes.append(currentAttribute)
            currentAttribute = attribute
        }
    }
    mergedAttributes.append(currentAttribute)

    return mergedAttributes
}
