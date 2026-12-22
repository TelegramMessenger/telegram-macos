#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import LoomCore

final class EditableInputEmojiPresentation {
    struct Placement {
        let key: String
        let sourceIndex: Int
        let frame: CGRect
        let mediaSize: CGSize
    }

    static let document = EditableLoom.document("input.editable.emoji")

    private let runtime: LoomRuntime

    init(runtime: LoomRuntime) {
        self.runtime = runtime
    }

    func placements(_ emojiRects: [(CGRect, TextInputTextCustomEmojiAttribute)]) -> [Placement] {
        runtime.handle("reset")
        var result: [Placement] = []
        result.reserveCapacity(emojiRects.count)
        for start in stride(from: 0, to: emojiRects.count, by: 64) {
            let batch = emojiRects[start ..< min(start + 64, emojiRects.count)]
            let input: [Value] = batch.map { rect, attribute in
                .list([.string(String(attribute.fileId)), .list([
                    .double(Double(rect.minX)), .double(Double(rect.minY)),
                    .double(Double(rect.width)), .double(Double(rect.height))
                ])])
            }
            runtime.handle("place", [.list(input)])
            for (index, value) in (runtime.value(of: "placements")?.asList ?? []).enumerated() where index < batch.count {
                guard case let .record(placement) = value, let key = placement["key"]?.asString,
                      let frame = Self.rect(placement["frame"]), let size = placement["mediaSize"]?.asList,
                      let width = size.finiteDouble(at: 0), let height = size.finiteDouble(at: 1) else { continue }
                result.append(Placement(key: key, sourceIndex: start + index, frame: frame, mediaSize: CGSize(width: width, height: height)))
            }
        }
        return result
    }

    func mediaFrame(in size: CGSize, for media: CGSize) -> CGRect {
        runtime.handle("center", [Self.size(size), Self.size(media)])
        return Self.rect(runtime.value(of: "mediaFrame")) ?? CGRect(origin: .zero, size: media)
    }

    private static func size(_ size: CGSize) -> Value {
        .list([.double(Double(size.width)), .double(Double(size.height))])
    }

    private static func rect(_ value: Value?) -> CGRect? {
        guard let fields = value?.asList, let x = fields.finiteDouble(at: 0), let y = fields.finiteDouble(at: 1),
              let w = fields.finiteDouble(at: 2), let h = fields.finiteDouble(at: 3) else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
