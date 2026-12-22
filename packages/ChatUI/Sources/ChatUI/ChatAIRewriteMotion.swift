import Foundation

enum ChatAIRewriteMotion {
    static let minimumProcessing = 0.18
    static let revealDuration = 0.70
    static let departureStart = 0.60
    static let departureDuration = 0.22

    static func ease(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    static func wordProgress(index: Int, count: Int, elapsed: Double) -> Double {
        let focusDuration = 0.28
        let onset = (revealDuration - focusDuration) * Double(index) / Double(max(1, count - 1))
        return ease((elapsed - onset) / focusDuration)
    }

    static func wordRanges(in text: String, within range: NSRange, limit: Int = 160) -> [NSRange] {
        let utf16 = text.utf16
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: utf16.count))
        guard clamped.length > 0, limit > 0 else { return [] }
        let scalars = text.unicodeScalars
        let endOffset = NSMaxRange(clamped)
        var offset = clamped.location
        var index = utf16.index(utf16.startIndex, offsetBy: offset)
        var ranges: [NSRange] = []
        var runStart: Int?
        while offset < endOffset {
            let unit = utf16[index]
            let isSpace: Bool
            let step: Int
            if unit < 0x80 {
                isSpace = unit == 0x20 || (unit >= 0x09 && unit <= 0x0D)
                step = 1
            } else if let scalarIndex = index.samePosition(in: scalars) {
                let scalar = scalars[scalarIndex]
                let scalarUnits = scalar.utf16.count
                if offset + scalarUnits <= endOffset {
                    isSpace = scalar.properties.isWhitespace
                    step = scalarUnits
                } else {
                    isSpace = false
                    step = 1
                }
            } else {
                isSpace = false
                step = 1
            }
            if isSpace {
                if let start = runStart {
                    ranges.append(NSRange(location: start, length: offset - start))
                    runStart = nil
                    if ranges.count == limit { return ranges }
                }
            } else if runStart == nil {
                runStart = offset
            }
            offset += step
            index = utf16.index(index, offsetBy: step)
        }
        if let start = runStart, ranges.count < limit {
            ranges.append(NSRange(location: start, length: offset - start))
        }
        return ranges
    }
}
