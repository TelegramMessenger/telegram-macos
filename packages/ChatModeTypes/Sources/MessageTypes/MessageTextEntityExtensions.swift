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
        case .Unknown:
            return 0
        case .Mention:
            return 1
        case .Hashtag:
            return 2
        case .BotCommand:
            return 3
        case .Url:
            return 4
        case .Email:
            return 5
        case .Bold:
            return 6
        case .Italic:
            return 7
        case .TextUrl:
            return 10
        case .TextMention:
            return 11
        case .PhoneNumber:
            return 12
        case .Strikethrough:
            return 13
        case .Underline:
            return 15
        case .BankCard:
            return 16
        case .Spoiler:
            return 17
        case .CustomEmoji:
            return 18
        case .Custom:
            return 19
        case .Code:
            return 20
        case .Pre:
            return 21
        case .BlockQuote:
            return 22
        case .FormattedDate:
            return 23
        case .TonAddress:
            return 24
        }
    }
}

private func payloadRanks<T: Hashable & Comparable>(_ values: [T]) -> [T: Int64] {
    Dictionary(uniqueKeysWithValues: Set(values).sorted().enumerated().map { ($0.element, Int64($0.offset + 1)) })
}

public func concatMessageAttributes(_ attributes: [MessageTextEntity]) -> [MessageTextEntity] {
    guard attributes.count > 1 else { return attributes }

    if attributes.count == 2, attributes[0].weight != attributes[1].weight || attributes[0].isSameAttribute(attributes[1]) {
        var a = attributes[0], b = attributes[1]
        if (a.weight, a.range.lowerBound, a.range.upperBound) > (b.weight, b.range.lowerBound, b.range.upperBound) { swap(&a, &b) }
        if a.isSameAttribute(b), a.intersectsOrAdjacent(with: b) { a.merge(with: b); return [a] }
        return [a, b]
    }
    let pre = payloadRanks(attributes.compactMap { attribute in
        if case let .Pre(language?) = attribute.type { return language }
        return nil
    })
    let urls = payloadRanks(attributes.compactMap { attribute in
        if case let .TextUrl(url) = attribute.type { return url }
        return nil
    })
    let mentions = payloadRanks(attributes.compactMap { attribute in
        if case let .TextMention(peer) = attribute.type { return peer }
        return nil
    })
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
    precondition(status == TELEGRAM_RUST_DONE)
    var mergedAttributes = [MessageTextEntity]()
    mergedAttributes.reserveCapacity(attributes.count)

    var currentAttribute = attributes[Int(order[0])]

    for index in order.dropFirst() {
        let attribute = attributes[Int(index)]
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
