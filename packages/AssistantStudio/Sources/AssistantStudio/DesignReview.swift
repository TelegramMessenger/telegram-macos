import Foundation

extension LoomDesignReview {
    public struct Render {
        public var theme: String
        public var width, height: Int
        public var png: Data
        public var layout: [[String: Any]] = []
    }

    public static let renderWidths = [380, 720]
    public static let renderThemes = ["Day", "Night"]

    public static func report(id: String, source: String, renders: [Render], renderErrors: [String] = [], mockData: Bool = false) -> [String: Any] {
        let found = findings(source)
        var counts: [String: Int] = [:]
        for finding in found { counts[finding.severity.rawValue, default: 0] += 1 }
        var out: [String: Any] = [
            "id": id,
            "findings": found.map(\.json),
            "counts": counts,
            "rendered": renders.map { ["theme": $0.theme, "width": $0.width, "height": $0.height, "bytes": $0.png.count, "layout": $0.layout] as [String: Any] },
            "checked": rules.map { "\($0.id): \($0.checks)" },
            "notChecked": "Look at the pictures for what rules can't see: optical centring, one radius family, at most one accent-filled element, chrome in the text colour, glass only on floating things, and motion.",
            "data": mockData ? "The screen's own mock scenario (\(id).mock.json or .mock.loom): synthetic data, no account data." : "No account data and no mock scenario, so sources stay at their initial values and lists show their loading or empty state."
        ]
        if !renderErrors.isEmpty { out["renderErrors"] = renderErrors }
        let blank = renders.filter { isBlank($0.png) }.map { "\($0.theme) \($0.width)" }
        if !blank.isEmpty {
            out["blankRenders"] = blank
            out["blankNote"] = mockData
                ? "These renders are one flat colour although a mock scenario was applied: check that its library values match the screen's sources."
                : "These renders are one flat colour: the screen draws nothing until its data loads. Add \(id).mock.json beside the screen with the source values (loom_docs \"testing/mock-files-and-scenarios\") so reviews show real content, and judge the empty and loading states here."
        }
        return out
    }
}
