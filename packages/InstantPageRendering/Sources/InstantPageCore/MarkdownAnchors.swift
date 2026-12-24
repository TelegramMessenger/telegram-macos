package struct MarkdownAnchors {
    private var suffixes: [String: Int] = [:]

    package init() {}

    package mutating func anchor(for heading: String) -> String? {
        let base = Self.slug(heading)
        guard !base.isEmpty else { return nil }
        var anchor = base
        while suffixes[anchor] != nil {
            suffixes[base, default: 0] += 1
            anchor = "\(base)-\(suffixes[base, default: 0])"
        }
        suffixes[anchor] = 0
        return anchor
    }

    private static func slug(_ heading: String) -> String {
        String(String.UnicodeScalarView(heading.lowercased().unicodeScalars.compactMap { $0 == " " ? "-" : keeps($0) ? $0 : nil }))
    }

    private static func keeps(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .decimalNumber, .connectorPunctuation, .dashPunctuation where scalar == "-", .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return scalar.properties.isAlphabetic
        }
    }
}
