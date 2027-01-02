import Foundation
import LoomApp

package struct StoryNotePlacement: Codable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case center, widthFraction, rotation
    }

    private var centerX: CGFloat, centerY: CGFloat
    package var widthFraction: CGFloat
    package var rotation: CGFloat?

    package var center: CGPoint {
        get { CGPoint(x: centerX, y: centerY) }
        set { (centerX, centerY) = (newValue.x, newValue.y) }
    }

    package init(center: CGPoint = CGPoint(x: 0.805, y: 0.204375), widthFraction: CGFloat = 0.3, rotation: CGFloat? = nil) {
        (centerX, centerY, self.widthFraction, self.rotation) = (center.x, center.y, widthFraction, rotation)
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
        let frame = StoryEdit.inset([canvas.width, canvas.height, centerX, centerY, widthFraction, constrained ? 1 : 0], count: 3)
        return Self.square(x: frame[0], y: frame[1], size: frame[2])
    }

    package func contains(_ point: CGPoint) -> Bool {
        StoryEdit.hitInset([centerX, centerY, widthFraction, point.x, point.y], count: 1)[0] == 1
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
