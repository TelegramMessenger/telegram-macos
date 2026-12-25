import Foundation

#if os(Windows)
private let separators: Set<Character> = ["/", "\\"]
#else
private let separators: Set<Character> = ["/"]
#endif

public extension String {
    var pathWithSingleSlashes: NSString {
        reduce(into: "") { if !separators.contains($1) || $0.last.map(separators.contains) != true { $0.append($1) } } as NSString
    }
}
