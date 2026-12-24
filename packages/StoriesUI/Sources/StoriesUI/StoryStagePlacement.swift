import Foundation
import LoomCore

enum StoryStagePlacement {
    static let mediaSize = CGSize(width: 9 * 40, height: 16 * 40)

    static func rect(_ value: Value?) -> CGRect? {
        guard case let .record(rect)? = value, let x = rect["x"]?.asDouble, let y = rect["y"]?.asDouble,
              let w = rect["w"]?.asDouble, let h = rect["h"]?.asDouble else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    static func content(_ layout: LoomRuntime, in size: CGSize, frame: CGSize, windowWidth: CGFloat, scale: CGFloat, input: String, wide: Bool, recording: Bool) -> (container: CGRect, media: CGRect, input: CGRect)? {
        let measurements: Value = .record([
            "frameWidth": .double(Double(frame.width)), "frameHeight": .double(Double(frame.height)), "pixelScale": .double(Double(scale)),
            "layoutWidth": .double(Double(size.width)), "layoutHeight": .double(Double(size.height)), "input": .string(input), "windowWidth": .double(Double(windowWidth)),
            "mediaWidth": .double(Double(mediaSize.width)), "mediaHeight": .double(Double(mediaSize.height)), "wide": .bool(wide), "recording": .bool(recording),
        ])
        guard layout.handle("placeContent", [measurements]), case let .record(placement)? = layout.value(of: "contentPlacement"),
              let container = rect(placement["container"]), let media = rect(placement["media"]), let bar = rect(placement["input"]) else { return nil }
        return (container, media, bar)
    }
}
