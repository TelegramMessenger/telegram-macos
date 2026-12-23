import Foundation

public extension String {
    var portablePathExtension: String {
        let scalars = unicodeScalars
        var end = scalars.endIndex
        while end > scalars.startIndex {
            let previous = scalars.index(before: end)
            if scalars[previous] == "/" {
                end = previous
            } else {
                break
            }
        }
        guard end > scalars.startIndex else {
            return ""
        }
        var componentStart = end
        while componentStart > scalars.startIndex {
            let previous = scalars.index(before: componentStart)
            if scalars[previous] == "/" {
                break
            }
            componentStart = previous
        }
        var lastDot: String.UnicodeScalarView.Index?
        var index = componentStart
        while index < end {
            if scalars[index] == "." {
                lastDot = index
            }
            index = scalars.index(after: index)
        }
        guard let dot = lastDot, dot != componentStart else {
            return ""
        }
        let extensionStart = scalars.index(after: dot)
        guard extensionStart < end else {
            return ""
        }
        return String(scalars[extensionStart..<end])
    }

    func portableAppendingPathExtension(_ ext: String) -> String? {
        guard !ext.isEmpty, !ext.unicodeScalars.contains("/") else {
            return nil
        }
        let scalars = unicodeScalars
        var end = scalars.endIndex
        while end > scalars.startIndex {
            let previous = scalars.index(before: end)
            if scalars[previous] == "/" {
                end = previous
            } else {
                break
            }
        }
        guard end > scalars.startIndex else {
            return nil
        }
        return String(scalars[..<end]) + "." + ext
    }
}
