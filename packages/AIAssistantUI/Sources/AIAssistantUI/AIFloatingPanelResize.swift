import Foundation
import InputDataUI
import LoomApp
import PlatformServices

enum AIFloatingPanelResize {
    static let sizeKey = "ai_floating_panel_size"

    private static let cursors: [String: PlatformCursorShape] = [
        "left": .frameResize(.left), "right": .frameResize(.right), "top": .frameResize(.top), "bottom": .frameResize(.bottom),
        "topLeft": .frameResize(.topLeft), "topRight": .frameResize(.topRight), "bottomLeft": .frameResize(.bottomLeft), "bottomRight": .frameResize(.bottomRight)
    ]

    private static let layout: Rules = {
        guard let document = try? LoomScreenSource.bundled(id: "ai.floating.panel", bundle: .module).bundledDocument() else { preconditionFailure("Missing ai.floating.panel") }
        return Rules(document: document, trust: .app)
    }()

    private static func plan(_ name: String, _ arguments: Value...) -> LoomRecord {
        guard case let .record(plan)? = layout.run(name, arguments, reading: "plan") else { preconditionFailure("Missing plan for \(name)") }
        return plan
    }

    static func canvas(_ frame: NSRect) -> NSRect {
        plan("canvas", rect(frame)).frame("frame")
    }

    static func size(in bounds: NSRect, margin: CGFloat) -> NSSize {
        let stored = (UserDefaults.settings.array(forKey: sizeKey) as? [Double]).flatMap { $0.count == 2 ? Value.list($0.map(Value.double)) : nil }
        let size = plan("fit", stored ?? .null, rect(bounds), .double(margin))
        return NSSize(width: size.dimension("width"), height: size.dimension("height"))
    }

    static func store(_ size: NSSize) {
        UserDefaults.settings.set([Double(size.width), Double(size.height)], forKey: sizeKey)
    }

    static func cursor(_ name: Value?) -> PlatformCursorShape? {
        name?.asString.flatMap { cursors[$0] }
    }

    static func cursor(at point: NSPoint, in frame: NSRect, flipped: Bool) -> PlatformCursorShape? {
        cursor(plan("grip", .double(point.x), .double(point.y), rect(frame), .double(0), .bool(flipped))["name"])
    }

    static func rect(_ rect: NSRect) -> Value {
        .list([rect.minX, rect.minY, rect.width, rect.height].map { .double(Double($0)) })
    }
}
