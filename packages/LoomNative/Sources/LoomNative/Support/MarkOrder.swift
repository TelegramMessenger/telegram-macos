import Foundation

private let longMarkRunThreshold = 4

private struct MarkOrderResult {
    let scalars: [Unicode.Scalar]
    let changedRuns: [(scalarRange: Range<Int>, utf16Location: Int)]
    let sourcePositions: [Int]
    let utf16Locations: [Int]
}

private func combiningClass(_ scalar: Unicode.Scalar) -> UInt8 {
    return scalar.value < 0x0300 ? 0 : scalar.properties.canonicalCombiningClass.rawValue
}

private func markOrderResult(for string: String) -> MarkOrderResult? {
    var hasHighUnit = false
    for unit in string.utf16 where unit >= 0x0300 {
        hasHighUnit = true
        break
    }
    if !hasHighUnit {
        return nil
    }

    var currentRun = 0
    var hasLongRun = false
    for scalar in string.unicodeScalars {
        if combiningClass(scalar) != 0 {
            currentRun += 1
            if currentRun > longMarkRunThreshold {
                hasLongRun = true
                break
            }
        } else {
            currentRun = 0
        }
    }
    if !hasLongRun {
        return nil
    }

    var scalars = Array(string.unicodeScalars)
    var classes = [UInt8](repeating: 0, count: scalars.count)
    var utf16Locations = [Int](repeating: 0, count: scalars.count + 1)
    var location = 0
    for index in 0 ..< scalars.count {
        classes[index] = combiningClass(scalars[index])
        utf16Locations[index] = location
        location += scalars[index].value > 0xFFFF ? 2 : 1
    }
    utf16Locations[scalars.count] = location

    var changedRuns: [(scalarRange: Range<Int>, utf16Location: Int)] = []
    var sourcePositions = Array(0 ..< scalars.count)
    var index = 0
    while index < scalars.count {
        if classes[index] == 0 {
            index += 1
            continue
        }
        let start = index
        while index < scalars.count && classes[index] != 0 {
            index += 1
        }
        if index - start <= longMarkRunThreshold {
            continue
        }
        var keyed: [(combiningClass: UInt8, position: Int)] = []
        keyed.reserveCapacity(index - start)
        for position in start ..< index {
            keyed.append((classes[position], position))
        }
        keyed.sort { left, right in
            if left.combiningClass != right.combiningClass {
                return left.combiningClass < right.combiningClass
            }
            return left.position < right.position
        }
        var changed = false
        for offset in 0 ..< keyed.count where keyed[offset].position != start + offset {
            changed = true
            break
        }
        if !changed {
            continue
        }
        let original = Array(scalars[start ..< index])
        for offset in 0 ..< keyed.count {
            scalars[start + offset] = original[keyed[offset].position - start]
            sourcePositions[start + offset] = keyed[offset].position
        }
        changedRuns.append((start ..< index, utf16Locations[start]))
    }
    if changedRuns.isEmpty {
        return nil
    }
    return MarkOrderResult(scalars: scalars, changedRuns: changedRuns, sourcePositions: sourcePositions, utf16Locations: utf16Locations)
}

public extension String {
    var normalizedMarkOrder: String {
        guard let result = markOrderResult(for: self) else {
            return self
        }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: result.scalars)
        return String(view)
    }
}

public extension NSAttributedString {
    var normalizedMarkOrder: NSAttributedString {
        guard let result = markOrderResult(for: string) else {
            return self
        }
        let mutable = NSMutableAttributedString(attributedString: self)
        for run in result.changedRuns {
            let replacement = NSMutableAttributedString()
            for position in run.scalarRange {
                let source = result.sourcePositions[position]
                let location = result.utf16Locations[source]
                replacement.append(self.attributedSubstring(from: NSRange(location: location, length: result.utf16Locations[source + 1] - location)))
            }
            mutable.replaceCharacters(in: NSRange(location: run.utf16Location, length: replacement.length), with: replacement)
        }
        return mutable
    }
}
