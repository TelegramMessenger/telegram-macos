import Foundation
import InputDataUI
import LoomCore

enum NewsRowMeasurement {
    private static let compact = LoomShapeBuilder(["header", "body", "file", "thumbnail", "layout"])
    private static let layout = LoomShapeBuilder(["kind", "tokens", "header", "line"])
    private static let mediaSize = LoomShapeBuilder(["w", "h"])
    private static let expanded = LoomShapeBuilder([
        "kind", "header", "body", "fullBody", "preview", "media", "column",
        "files", "reactions", "reader", "more", "inline",
    ])

    private static let chips = LoomShapeBuilder(["kind", "header", "chips", "width", "tokens"])
    private static let empty = LoomShapeBuilder(["kind", "body", "action", "message"])
    private static let shimmer = LoomShapeBuilder(["kind", "height", "available"])
    private static let feedback = LoomShapeBuilder(["kind", "slim"])

    static let feedbackHeight = height(feedback.make(.string("feedback"), .bool(false)))
    static let slimFeedbackHeight = height(feedback.make(.string("feedback"), .bool(true)))
    static let channelHeight = height(.record(["kind": .string("channel")]))
    static let channelHeaderHeight = height(.record(["kind": .string("channelHeader")]))

    private static let geometry = LoomScreenSource.bundledPlan(id: "news.row.measurement", bundle: .module, input: "metrics")

    static func compactLayout(header: CGFloat, line: CGFloat) -> Geometry {
        plan(layout.make(.string("compactMetrics"), LoomSkinHost.chatTokens, number(header), number(line)))
    }

    static func compactHeight(header: CGFloat, body: CGFloat?, hasFile: Bool, thumbnail: Bool, layout: Geometry) -> CGFloat {
        height(compact.make(number(header), number(body), .bool(hasFile), .bool(thumbnail), layout.value))
    }

    static func expandedGeometry(header: CGFloat, body: CGFloat, fullBody: CGFloat?, preview: CGFloat?, media: [CGSize],
                                 column: CGFloat, files: Int, reactions: CGFloat?, reader: Bool,
                                 more: Bool, inline: Bool) -> Geometry {
        plan(expanded.make(.string("expanded"), number(header), number(body), number(fullBody), number(preview),
                              .list(media.map { mediaSize.make(number($0.width), number($0.height)) }), number(column), .int(files), number(reactions),
                              .bool(reader), .bool(more), .bool(inline)))
    }

    private static func plan(_ input: Value) -> Geometry {
        guard case let .record(fields) = geometry.evaluate(input) else { preconditionFailure("Invalid News row geometry") }
        return Geometry(fields: fields)
    }

    static func emptyHeight(_ message: LoomRecord, body: CGFloat, action: CGFloat?) -> CGFloat { height(empty.make(.string("empty"), number(body), number(action), .record(message))) }

    static func shimmerHeight(row: CGFloat, available: CGFloat) -> CGFloat { height(shimmer.make(.string("shimmer"), number(row), number(available))) }

    static var interestMetrics: Geometry { plan(layout.make(.string("interestMetrics"), LoomSkinHost.chatTokens, .null, .null)) }
    static func interestGeometry(header: CGFloat, widths: [CGFloat], width: CGFloat) -> Geometry {
        plan(chips.make(.string("interests"), number(header), .list(widths.map { number($0) }), number(width), LoomSkinHost.chatTokens))
    }

    static func wrappedHeight(kind: String, header: CGFloat = 0, widths: [CGFloat], width: CGFloat) -> CGFloat {
        height(chips.make(.string(kind), number(header), .list(widths.map { number($0) }), number(width), .null))
    }

    private static func number(_ value: CGFloat?) -> Value { value.map { .double(Double($0)) } ?? .null }

    private static func height(_ input: Value) -> CGFloat {
        guard let height = geometry.evaluate(input).asDouble else { preconditionFailure("Invalid News row height") }
        return CGFloat(height)
    }

    struct Geometry {
        fileprivate let fields: LoomRecord

        var value: Value { .record(fields) }
        var semibold: Bool { number("semibold") == 1 }
        var chipLeading: CGFloat { number("chipLeading") }
        var inset: CGFloat { number("inset") }
        var padding: CGFloat { number("padding") }
        var side: CGFloat { number("side") }
        var reserve: CGFloat { number("reserve") }
        var lines: Int { Int(number("lines")) }
        var height: CGFloat { number("height") }
        var fullHeight: CGFloat { number("fullHeight") }
        var fullTail: CGFloat { number("fullTail") }
        var bodyY: CGFloat { number("bodyY") }
        var previewY: CGFloat { number("previewY") }
        var galleryY: CGFloat { number("galleryY") }
        var filesY: CGFloat { number("filesY") }
        var reactionsY: CGFloat { number("reactionsY") }
        var actionsY: CGFloat? { fields["actionsY"]?.asDouble.map { CGFloat($0) } }

        var gallery: (isGrid: Bool, width: CGFloat, height: CGFloat, tiles: [CGRect]) {
            guard case let .record(gallery)? = fields["gallery"], let tiles = gallery["tiles"]?.asList else {
                preconditionFailure("Missing News gallery measurement")
            }
            return (gallery["grid"]?.isTruthy == true, number("width", in: gallery), number("height", in: gallery), tiles.map {
                guard case let .record(tile) = $0 else { preconditionFailure("Invalid News tile measurement") }
                return CGRect(x: number("x", in: tile), y: number("y", in: tile),
                              width: number("w", in: tile), height: number("h", in: tile))
            })
        }

        private func number(_ name: String) -> CGFloat { number(name, in: fields) }

        private func number(_ name: String, in fields: LoomRecord) -> CGFloat {
            guard let number = fields[name]?.asDouble else {
                preconditionFailure("Missing News row measurement \(name)")
            }
            return CGFloat(number)
        }
    }
}
