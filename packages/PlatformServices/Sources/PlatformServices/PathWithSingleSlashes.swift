import Foundation

public extension String {
    var pathWithSingleSlashes: NSString {
        guard contains("//") else { return self as NSString }
        var path = ""
        for character in self where character != "/" || path.last != "/" { path.append(character) }
        return path as NSString
    }
}
