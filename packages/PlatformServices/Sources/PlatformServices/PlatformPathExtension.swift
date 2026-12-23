import Foundation

public extension String {
    var portablePathExtension: String {
        #if os(Windows)
        return pathExtension(separators: ["/", "\\"])
        #else
        return pathExtension(separators: ["/"])
        #endif
    }

    func portableAppendingPathExtension(_ ext: String) -> String? {
        #if os(Windows)
        return appendingPathExtension(ext, separators: ["/", "\\"])
        #else
        return appendingPathExtension(ext, separators: ["/"])
        #endif
    }
}

extension String {
    func pathExtension(separators: Set<Unicode.Scalar>) -> String {
        let component = trimmingTrailing(separators).reversed().prefix { !separators.contains($0) }
        guard let dot = component.firstIndex(of: "."), component.index(after: dot) != component.endIndex else { return "" }
        return String(String.UnicodeScalarView(component[..<dot].reversed()))
    }

    func appendingPathExtension(_ ext: String, separators: Set<Unicode.Scalar>) -> String? {
        let path = trimmingTrailing(separators)
        guard !ext.isEmpty, !path.isEmpty, !ext.unicodeScalars.contains(where: separators.contains) else { return nil }
        return String(path) + "." + ext
    }

    private func trimmingTrailing(_ separators: Set<Unicode.Scalar>) -> Substring.UnicodeScalarView {
        let scalars = unicodeScalars
        let end = scalars.lastIndex { !separators.contains($0) }.map(scalars.index(after:))
        return scalars[..<(end ?? scalars.startIndex)]
    }
}
