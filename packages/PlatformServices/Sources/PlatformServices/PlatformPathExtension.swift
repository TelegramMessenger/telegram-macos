import Foundation

public extension String {
    var portablePathExtension: String {
        guard let name = unicodeScalars.split(separator: "/").last, let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        return String(name[name.index(after: dot)...])
    }

    func portableAppendingPathExtension(_ ext: String) -> String? {
        var path = unicodeScalars[...]
        while path.last == "/" { path.removeLast() }
        guard !path.isEmpty, !ext.isEmpty, !ext.unicodeScalars.contains("/") else { return nil }
        return String(path) + "." + ext
    }
}
