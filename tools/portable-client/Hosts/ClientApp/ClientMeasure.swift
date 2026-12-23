import CLoomHost
import Foundation
import LoomCore

final class ClientMeasure {
    weak var screen: Screen?

    func install(_ libraries: LoomLibraries) {
        func size(_ arguments: [Value], _ width: (TextBlock) -> Double) -> Value {
            guard let block = block(arguments) else { return [0, 0, 0] }
            return [.double(width(block)), .double(Double(block.size.height)), .int(block.lines)]
        }
        libraries.implement("text.measure") { arguments in size(arguments) { Double($0.size.width) } }
        libraries.implement("text.size") { arguments in size(arguments) { $0.widths.max() ?? 0 } }
        libraries.implement("text.font") { [self] arguments in
            guard let block = block(["x"] + arguments) else { return .null }
            return ["ascender": .double(block.ascent), "descender": .double(-block.descent), "leading": 0, "capHeight": .double(Self.capital(["x"] + arguments))]
        }
        libraries.implement("text.lines") { [self] arguments in
            guard let block = block(arguments), let text = arguments[0].asString, block.lines == 1 else { return .null }
            return [["text": .string(text), "index": 0, "length": .int(text.utf16.count), "width": .double(block.widths[0]), "baseline": .double(block.baselines[0])]]
        }
        libraries.implement("text.ink") { [self] arguments in
            guard let block = block(arguments), block.lines == 1 else { return .null }
            let height = Self.capital(arguments)
            return [0, .double(-height), .double(block.widths[0]), .double(height)]
        }
    }

    private static func capital(_ arguments: [Value]) -> Double { Double(font(arguments, nil).size ?? 13) * 0.7 }

    private static func font(_ arguments: [Value], _ weight: String?) -> FontSpec {
        let font = arguments.count > 1 ? arguments[1] : .null
        return FontSpec(size: CGFloat(font.asDouble ?? font.fields?["size"]?.asDouble ?? 13), weight: weight ?? font.fields?["weight"]?.asString)
    }

    private func block(_ arguments: [Value]) -> TextBlock? {
        guard let screen, let source = arguments.first else { return nil }
        let runs = source.asList?.compactMap(\.fields) ?? [["text": source]]
        let spans = runs.compactMap { run -> Span? in
            guard let text = run["text"]?.asString, !text.isEmpty else { return nil }
            return Span(text: text, face: screen.face(Self.font(arguments, run["weight"]?.asString)))
        }
        return spans.isEmpty ? nil : screen.text(spans, width: arguments.count > 2 ? arguments[2].asDouble ?? .infinity : .infinity)
    }
}

extension Painter {
    func cut(_ mask: [String: Value], _ canvas: Canvas, _ gradient: Gradient?, _ ink: Ink?) -> Bool {
        guard let data = mask["path"]?.asString, let ink = ink ?? gradient?.stops.first?.ink, let vector = images.path(data), let node = vector.content.nodes.first(where: { !$0.group && $0.verbCount > 0 }) else { return false }
        loom_path_begin()
        canvas.trace(vector.content, node)
        if let gradient {
            loom_gradient(Float(gradient.angle))
            for stop in gradient.stops { loom_gradient_stop(Float(stop.at), stop.ink.faded(canvas.alpha).packed) }
        }
        let color = ink.faded(canvas.alpha).packed
        if let width = mask["stroke"]?.asDouble {
            loom_path_stroke(color, Float(width * canvas.t.magnitude), mask["cap"]?.asString == "round" ? 1 : 0, 0)
        } else {
            loom_path_fill(color, false)
        }
        return true
    }
}
