import Foundation
import LoomCore

package struct StoryNotePlacement: Codable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case center, widthFraction, rotation
    }

    private var centerX: CGFloat
    private var centerY: CGFloat
    package var widthFraction: CGFloat
    package var rotation: CGFloat?

    package var center: CGPoint {
        get { CGPoint(x: centerX, y: centerY) }
        set { (centerX, centerY) = (newValue.x, newValue.y) }
    }

    package init(center: CGPoint = CGPoint(x: 0.805, y: 0.204375), widthFraction: CGFloat = 0.3, rotation: CGFloat? = nil) {
        self.centerX = center.x
        self.centerY = center.y
        self.widthFraction = widthFraction
        self.rotation = rotation
    }

    package init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        var center = try values.nestedUnkeyedContainer(forKey: .center)
        self.centerX = try center.decode(CGFloat.self)
        self.centerY = try center.decode(CGFloat.self)
        self.widthFraction = try values.decode(CGFloat.self, forKey: .widthFraction)
        self.rotation = try values.decodeIfPresent(CGFloat.self, forKey: .rotation)
    }

    package func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        var center = values.nestedUnkeyedContainer(forKey: .center)
        try center.encode(centerX)
        try center.encode(centerY)
        try values.encode(widthFraction, forKey: .widthFraction)
        try values.encodeIfPresent(rotation, forKey: .rotation)
    }

    package func frame(in canvas: CGSize, constrained: Bool = true) -> CGRect {
        guard canvas.width > 0, canvas.height > 0 else { return CGRect() }
        let widthFraction = widthFraction.isFinite ? widthFraction : 0.3
        let fraction = constrained ? min(0.65, max(0.15, widthFraction)) : max(0, widthFraction)
        let width = canvas.width * fraction
        let size = constrained ? min(canvas.height, width) : width
        let x = (center.x.isFinite ? center.x : Self().center.x) * canvas.width - size / 2
        let y = (center.y.isFinite ? center.y : Self().center.y) * canvas.height - size / 2
        guard constrained else { return Self.square(x: x, y: y, size: size) }
        return Self.square(x: min(canvas.width - size, max(0, x)), y: min(canvas.height - size, max(0, y)), size: size)
    }

    package func contains(_ point: CGPoint) -> Bool {
        let frame = frame(in: CGSize(width: 9, height: 16))
        return hypot(point.x * 9 - frame.midX, point.y * 16 - frame.midY) <= frame.width / 2
    }

    package func selection(in stage: CGSize, constrained: Bool) -> Value {
        guard stage.width > 0, stage.height > 0 else { return .null }
        let frame = frame(in: stage, constrained: constrained)
        return .record(["x": .double(frame.minX), "y": .double(frame.minY), "size": .double(frame.width),
                        "rotation": .double(Double(rotation ?? 0)), "constrained": .bool(constrained)])
    }

    package func drawnFrame(in image: CGRect) -> CGRect {
        let frame = frame(in: image.size)
        return Self.square(x: image.origin.x + frame.origin.x,
                           y: image.origin.y + image.size.height - (frame.origin.y + frame.size.height), size: frame.size.width)
    }

    private static func square(x: CGFloat, y: CGFloat, size: CGFloat) -> CGRect {
        CGRect(origin: CGPoint(x: x, y: y), size: CGSize(width: size, height: size))
    }
}
