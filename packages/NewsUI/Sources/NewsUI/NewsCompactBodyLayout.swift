#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme

struct NewsCompactBodyContent {
    private static let plan = LoomScreenSource.bundledPlan(id: "news.post.text", bundle: .module, input: "post")

    let text: NewsCompactText
    let spans: Value

    init(text: NewsCompactText) {
        self.text = text
        spans = text.length > 0 ? Self.plan.evaluate(text.value) : .list([])
    }

    var isEmpty: Bool { text.length == 0 }

    func size(width: CGFloat, lines: Int) -> CGSize {
        guard !isEmpty else { return .zero }
        var metrics = LoomSpans.parse(spans)
        for index in metrics.runs.indices {
            metrics.runs[index].spoiler = false
            metrics.runs[index].underline = false
        }
        return TextSystem.shapeSpans(LoomParsedSpans(metrics), font: FontSpec(size: theme.fontSize), theme: .light,
                                     maxWidth: width, lineLimit: lines)?.size ?? .zero
    }
}
