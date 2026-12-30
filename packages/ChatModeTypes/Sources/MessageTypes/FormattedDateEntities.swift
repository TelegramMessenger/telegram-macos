import Foundation
import TelegramCore

public extension EngineRawMessage {
    var shownText: (text: String, entities: [MessageTextEntity]) {
        let marks = attributes.lazy.compactMap { $0 as? TextEntitiesMessageAttribute }.first?.entities ?? []
        return resolveFormattedDateEntities(text, entities: marks)
    }
}

public func resolveFormattedDateEntities(_ input: String, entities: [MessageTextEntity], normalize: (String) -> String = { $0 }) -> (text: String, entities: [MessageTextEntity]) {
    let text = normalize(input)
    var dateEntities: [(entityIndex: Int, range: Range<Int>, format: MessageTextEntityType.DateTimeFormat, date: Int32)] = []
    for (index, entity) in entities.enumerated() {
        if case let .FormattedDate(format?, date) = entity.type {
            dateEntities.append((index, entity.range, format, date))
        }
    }
    if dateEntities.isEmpty {
        return (text, entities)
    }
    dateEntities.sort { $0.range.lowerBound < $1.range.lowerBound }

    let source = text as NSString
    let sourceLength = source.length
    var result = ""
    result.reserveCapacity(sourceLength)
    var replacements: [(original: Range<Int>, shown: Range<Int>, shift: Int)] = []
    replacements.reserveCapacity(dateEntities.count)
    var replacementByEntity = [Int](repeating: -1, count: entities.count)
    var lastRawUpper = Int.min
    var cursor = 0
    for item in dateEntities where item.range.lowerBound >= lastRawUpper {
        lastRawUpper = item.range.upperBound
        let formatted = formatDateTimeEntity(format: item.format, date: item.date)
        let lower = max(cursor, min(item.range.lowerBound, sourceLength))
        let upper = max(lower, min(item.range.upperBound, sourceLength))
        result += source.substring(with: NSRange(cursor ..< lower))
        result += formatted
        let start = lower + (replacements.last?.shift ?? 0)
        let end = start + formatted.utf16.count
        replacementByEntity[item.entityIndex] = replacements.count
        replacements.append((lower ..< upper, start ..< end, end - upper))
        cursor = upper
    }
    result += source.substring(with: NSRange(cursor ..< sourceLength))

    func mapOffset(_ offset: Int, isUpperBound: Bool) -> Int {
        var lo = 0
        var hi = replacements.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            let range = replacements[mid].original
            if offset > range.upperBound || (offset == range.upperBound && (!range.isEmpty || !isUpperBound)) {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        if lo < replacements.count, offset > replacements[lo].original.lowerBound {
            let shown = replacements[lo].shown
            return isUpperBound ? shown.upperBound : shown.lowerBound
        }
        return lo == 0 ? offset : offset + replacements[lo - 1].shift
    }

    let mapped = entities.enumerated().map { index, entity in
        let replacementIndex = replacementByEntity[index]
        if replacementIndex >= 0 {
            return MessageTextEntity(range: replacements[replacementIndex].shown, type: entity.type)
        }
        let lower = mapOffset(entity.range.lowerBound, isUpperBound: false)
        let upper = mapOffset(entity.range.upperBound, isUpperBound: true)
        return MessageTextEntity(range: lower ..< max(lower, upper), type: entity.type)
    }
    return (normalize(result), mapped)
}
