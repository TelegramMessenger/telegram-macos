#if canImport(CoreGraphics)
import CoreGraphics
#endif
import ChatCore
import Foundation
import LoomCore

enum ChatLoomDrawnSeparatorLayout {
    private static let document = ChatPresentationDocument("chat.history.separator.layout", bundle: ChatDrawnRowsBundle.bundle)

    static func plan(_ handler: String, row: [String: Value], metrics: [String: Value]) -> LoomRecord? {
        guard case let .record(layout)? = document.value(handler, [.record(LoomRecord(row)), .record(LoomRecord(metrics))], slot: "layout") else { return nil }
        return layout
    }

    static var column: [String: Value] {
        let metrics = ChatHistoryMetrics.current
        return ["wideWidth": .double(metrics.historyWideWidth), "column": .double(metrics.historyColumn)]
    }

    static func size(_ size: CGSize) -> Value {
        .record(LoomRecord(["w": .double(size.width), "h": .double(size.height)]))
    }

    static func frame(_ value: Value?) -> CGRect? {
        guard let values = value?.asList, values.count == 4, let x = values[0].asFiniteDouble,
              let y = values[1].asFiniteDouble, let w = values[2].asFiniteDouble, let h = values[3].asFiniteDouble,
              w >= 0, h >= 0 else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    static func point(_ value: Value?) -> CGPoint? {
        guard let values = value?.asList, values.count == 2, let x = values[0].asFiniteDouble, let y = values[1].asFiniteDouble else { return nil }
        return CGPoint(x: x, y: y)
    }
}

extension ChatLoomDrawnService {
    public struct DateFrames {
        public let pill: CGRect
        public let text: CGRect
        public let counter: CGRect?
        public let radius: CGFloat
    }

    public static func dateFrames(textSize: CGSize, counterSize: CGSize?, width: CGFloat, height: CGFloat,
                                  vertical: Bool, list: Bool, floating: Bool, expanded: Bool) -> DateFrames? {
        let layout = ChatLoomDrawnSeparatorLayout.plan("date", row: [
            "w": .double(width), "h": .double(height), "text": ChatLoomDrawnSeparatorLayout.size(textSize),
            "count": counterSize.map(ChatLoomDrawnSeparatorLayout.size) ?? .null, "vertical": .bool(vertical),
            "list": .bool(list), "floating": .bool(floating), "expanded": .bool(expanded)
        ], metrics: dateMetrics)
        guard let pill = ChatLoomDrawnSeparatorLayout.frame(layout?["pill"]), ChatLoomDrawnRecord.validRect(pill),
              let text = ChatLoomDrawnSeparatorLayout.frame(layout?["text"]),
              let radius = layout?["radius"]?.asFiniteDouble, layout?["countAlpha"]?.asFiniteDouble != nil else { return nil }
        return DateFrames(pill: pill, text: text, counter: ChatLoomDrawnSeparatorLayout.frame(layout?["count"]), radius: radius)
    }
    public static var dateMetrics: [String: Value] {
        let metrics = ChatHistoryMetrics.current
        return [
            "listWidth": .double(ChatCompactRowGeometry.listColumnMaxWidth), "verticalOffset": .double(metrics.serviceVerticalTopicOffset),
            "dateInset": .double(metrics.datePillMaximumWidthInset), "verticalDateInset": .double(metrics.datePillVerticalTopicWidthInset),
            "pillX": .double(metrics.servicePillHorizontalInset), "pillY": .double(metrics.servicePillVerticalInset), "pillTop": .double(metrics.datePillTop),
            "counterGap": .double(metrics.dateCounterGap), "fullWidth": .bool(metrics.datePillFullWidth)
        ].merging(ChatLoomDrawnSeparatorLayout.column) { current, _ in current }
    }
}
