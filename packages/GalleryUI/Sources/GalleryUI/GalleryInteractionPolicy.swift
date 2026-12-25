import Foundation; import PlatformServices
import InputDataUI
import LoomCore

extension PlatformHost {
    func measuredFromBottom(_ frame: CGRect) -> CGRect {
        isFlipped ? CGRect(x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height) : frame
    }
}

final class GalleryInteractionPolicy {
    private static let document: Document = {
        let source = LoomScreenSource.bundled(id: "gallery.interaction", bundle: .module)
        guard let document = try? source.bundledDocument() else {
            preconditionFailure("Missing gallery interaction policy")
        }
        return document
    }()

    private lazy var runtime = LoomRuntime(document: Self.document, trust: .app)

    func decide(_ name: String, _ arguments: Value...) -> Value {
        runtime.handle(name, arguments)
        return runtime.value(of: "decision") ?? .null
    }

    func gifPlayerFrame(size: CGSize, quarterTurn: Bool) -> CGRect {
        Self.frame(decide("gifPlayerFrame", Self.sizeValue(size), .bool(quarterTurn)))
    }

    func pagerLayout(frame: CGRect, in host: PlatformHost, insets: PlatformEdgeInsets, item: CGSize?) -> (available: CGRect, presentation: CGRect, media: CGSize) {
        let edges: Value = [
            "left": .double(insets.left), "right": .double(insets.right),
            "top": .double(insets.top), "bottom": .double(insets.bottom),
        ]
        let result = decide("pagerLayout", Self.frameValue(frame), Self.sizeValue(host.frame.size), edges, item.map(Self.sizeValue) ?? .null)
        guard case let .record(layout) = result, case let .record(media)? = layout["media"] else { return (.zero, .zero, .zero) }
        let mediaSize = CGSize(width: media["w"]?.asDouble ?? 0, height: media["h"]?.asDouble ?? 0)
        return (Self.frame(layout["available"]), host.measuredFromBottom(Self.frame(layout["presentation"])), mediaSize)
    }

    func liveBadgeOrigin(frame: CGRect, size: CGSize, in host: PlatformHost) -> CGPoint {
        guard case let .record(origin) = decide("pagerLiveBadge", Self.frameValue(host.measuredFromBottom(frame)), .double(size.height)) else { return .zero }
        return host.measuredFromBottom(CGRect(origin: CGPoint(x: origin["x"]?.asDouble ?? 0, y: origin["y"]?.asDouble ?? 0), size: size)).origin
    }

    static func sizeValue(_ size: CGSize) -> Value {
        ["w": .double(size.width), "h": .double(size.height)]
    }

    private static func frameValue(_ frame: CGRect) -> Value {
        ["x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height)]
    }

    private static func frame(_ value: Value?) -> CGRect {
        guard case let .record(rect)? = value else { return .zero }
        return CGRect(x: rect["x"]?.asDouble ?? 0, y: rect["y"]?.asDouble ?? 0,
                      width: rect["w"]?.asDouble ?? 0, height: rect["h"]?.asDouble ?? 0)
    }
}
