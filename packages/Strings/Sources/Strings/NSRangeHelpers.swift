import Foundation

public extension NSRange {
    var min:Int {
        return self.location
    }
    var max:Int {
        return self.location + self.length
    }

    var isNone: Bool {
        return self.length == 0 && self.location == 0
    }

    func indexIn(_ index: Int) -> Bool {
        return NSLocationInRange(index, self)
    }
    init(string: String, range: Range<String.Index>) {
        let utf8 = string.utf16

        let location = utf8.distance(from: utf8.startIndex, to: range.lowerBound)
        let length = utf8.distance(from: range.lowerBound, to: range.upperBound)

        self.init(location: location, length: length)
    }
}
