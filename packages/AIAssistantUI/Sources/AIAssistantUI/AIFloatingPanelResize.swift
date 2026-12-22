import Foundation
import InputDataUI
import LoomCore
import PlatformServices

enum AIFloatingPanelResize {
    static let sizeKey = "ai_floating_panel_size"

    struct Grip {
        let cursor: PlatformCursorShape
        fileprivate let sides: Value
    }

    private static let cursors: [String: PlatformCursorShape] = [
        "left": .frameResize(.left), "right": .frameResize(.right), "top": .frameResize(.top), "bottom": .frameResize(.bottom),
        "topLeft": .frameResize(.topLeft), "topRight": .frameResize(.topRight), "bottomLeft": .frameResize(.bottomLeft), "bottomRight": .frameResize(.bottomRight)
    ]

    private static let layout: LoomLayoutPlan = {
        guard let document = try? LoomScreenSource.bundled(id: "ai.floating.panel", bundle: .module).bundledDocument() else { preconditionFailure("Missing ai.floating.panel") }
        return LoomLayoutPlan(document: document)
    }()

    static func canvas(_ frame: NSRect) -> NSRect {
        layout.evaluate("canvas", [rect(frame)]).frame("frame")
    }

    static func size(in bounds: NSRect, margin: CGFloat) -> NSSize {
        let stored = (UserDefaults.standard.array(forKey: sizeKey) as? [Double]).flatMap { $0.count == 2 ? Value.list($0.map(Value.double)) : nil }
        let size = layout.evaluate("fit", [stored ?? .null, rect(bounds), .double(margin)])
        return NSSize(width: size.dimension("width"), height: size.dimension("height"))
    }

    static func store(_ size: NSSize) {
        UserDefaults.standard.set([Double(size.width), Double(size.height)], forKey: sizeKey)
    }

    static func grip(at point: NSPoint, in frame: NSRect, slack: CGFloat, flipped: Bool) -> Grip? {
        let grip = layout.evaluate("grip", [.double(point.x), .double(point.y), rect(frame), .double(slack), .bool(flipped)])
        return grip["name"]?.asString.flatMap { cursors[$0] }.map { Grip(cursor: $0, sides: .record(grip)) }
    }

    static func resized(_ frame: NSRect, grip: Grip, by delta: CGVector, bounds: NSRect, margin: CGFloat) -> NSRect {
        layout.evaluate("resize", [rect(frame), grip.sides, .double(delta.dx), .double(delta.dy), rect(bounds), .double(margin)]).frame("frame")
    }

    private static func rect(_ rect: NSRect) -> Value {
        .list([rect.minX, rect.minY, rect.width, rect.height].map { .double(Double($0)) })
    }
}
