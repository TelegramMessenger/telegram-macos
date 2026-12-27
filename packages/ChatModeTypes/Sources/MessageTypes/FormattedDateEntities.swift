import Foundation
import Postbox
import TelegramCore

public extension Message {
    var shownText: (text: String, entities: [MessageTextEntity]) {
        let marks = attributes.lazy.compactMap { $0 as? TextEntitiesMessageAttribute }.first?.entities ?? []
        return resolveFormattedDateEntities(text, entities: marks)
    }
}

public func resolveFormattedDateEntities(_ text: String, entities: [MessageTextEntity]) -> (text: String, entities: [MessageTextEntity]) {
    var dateEntities: [(entityIndex: Int, range: Range<Int>, format: MessageTextEntityType.DateTimeFormat, date: Int32)] = []
    for (index, entity) in entities.enumerated() {
        if case let .FormattedDate(format?, date) = entity.type {
            dateEntities.append((index, entity.range, format, date))
        }
    }
    if dateEntities.isEmpty {
        return (text, entities)
    }
    if dateEntities.count > 1 {
        dateEntities.sort { $0.range.lowerBound < $1.range.lowerBound }
    }

    let source = text as NSString
    let sourceLength = source.length
    var replacements: [(lower: Int, upper: Int, newStart: Int, newLength: Int, cumulativeShift: Int, text: String, entityIndex: Int)] = []
    replacements.reserveCapacity(dateEntities.count)
    var lastRawUpper = Int.min
    var cursor = 0
    var runningShift = 0
    for item in dateEntities {
        if !replacements.isEmpty, item.range.lowerBound < lastRawUpper {
            continue
        }
        lastRawUpper = item.range.upperBound
        let formatted = formatDateTimeEntity(format: item.format, date: item.date)
        let lower = max(cursor, min(item.range.lowerBound, sourceLength))
        let upper = max(lower, min(item.range.upperBound, sourceLength))
        let newLength = formatted.utf16.count
        let newStart = lower + runningShift
        runningShift += newLength - (upper - lower)
        replacements.append((lower, upper, newStart, newLength, runningShift, formatted, item.entityIndex))
        cursor = upper
    }

    var result = ""
    result.reserveCapacity(max(0, sourceLength + runningShift))
    cursor = 0
    for replacement in replacements {
        if replacement.lower > cursor {
            result += source.substring(with: NSRange(location: cursor, length: replacement.lower - cursor))
        }
        result += replacement.text
        cursor = replacement.upper
    }
    if cursor < sourceLength {
        result += source.substring(with: NSRange(location: cursor, length: sourceLength - cursor))
    }

    let replacementCount = replacements.count
    var replacementByEntity: [Int] = []
    if replacementCount > 1 {
        replacementByEntity = [Int](repeating: -1, count: entities.count)
        for (replacementIndex, replacement) in replacements.enumerated() {
            replacementByEntity[replacement.entityIndex] = replacementIndex
        }
    }

    func mapOffset(_ offset: Int, isUpperBound: Bool) -> Int {
        if replacementCount == 1 {
            let replacement = replacements[0]
            if replacement.lower == replacement.upper {
                if offset > replacement.upper || (offset == replacement.upper && !isUpperBound) {
                    return offset + replacement.newLength
                }
                return offset
            }
            if offset >= replacement.upper {
                return offset + replacement.cumulativeShift
            }
            if offset > replacement.lower {
                return replacement.newStart + (isUpperBound ? replacement.newLength : 0)
            }
            return offset
        }
        var lo = 0
        var hi = replacementCount
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            let replacement = replacements[mid]
            if replacement.lower == replacement.upper {
                if offset > replacement.upper || (offset == replacement.upper && !isUpperBound) {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            } else if offset >= replacement.upper {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        if lo < replacementCount {
            let replacement = replacements[lo]
            if replacement.lower != replacement.upper, offset > replacement.lower {
                return replacement.newStart + (isUpperBound ? replacement.newLength : 0)
            }
        }
        let shift = lo > 0 ? replacements[lo - 1].cumulativeShift : 0
        return offset + shift
    }

    var mapped: [MessageTextEntity] = []
    mapped.reserveCapacity(entities.count)
    for (index, entity) in entities.enumerated() {
        if case .FormattedDate(.some, _) = entity.type {
            if replacementCount == 1 {
                let replacement = replacements[0]
                if replacement.entityIndex == index {
                    mapped.append(MessageTextEntity(range: replacement.newStart ..< (replacement.newStart + replacement.newLength), type: entity.type))
                    continue
                }
            } else {
                let replacementIndex = replacementByEntity[index]
                if replacementIndex >= 0 {
                    let replacement = replacements[replacementIndex]
                    mapped.append(MessageTextEntity(range: replacement.newStart ..< (replacement.newStart + replacement.newLength), type: entity.type))
                    continue
                }
            }
        }
        let lower = mapOffset(entity.range.lowerBound, isUpperBound: false)
        let upper = mapOffset(entity.range.upperBound, isUpperBound: true)
        mapped.append(MessageTextEntity(range: lower ..< max(lower, upper), type: entity.type))
    }
    return (result, mapped)
}
