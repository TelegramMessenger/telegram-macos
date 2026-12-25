import Foundation
import LottieRenderCore
import TLottieNative

private final class LottieKeyPath {
    private let path: OpaquePointer

    init?(_ text: String) {
        guard let path = tlottie_native_key_path_new(text) else { return nil }
        self.path = path
    }

    deinit { tlottie_native_key_path_free(path) }

    func enter(_ name: String, at depth: Int) -> Int? {
        var next = depth
        return tlottie_native_key_path_enter(path, name, &next) ? next : nil
    }

    func selects(_ name: String, at depth: Int) -> Bool { tlottie_native_key_path_selects(path, name, depth) }
}

private struct LottieShape {
    var kind = ""
    var name = ""
    var color: Int?
    var shapes: [LottieShape] = []
}

private struct LottieLayer {
    var kind: Int?
    var name = ""
    var asset = ""
    var shapes: [LottieShape] = []
}

private final class LottieReader {
    let json: [UInt8]
    private(set) var reads = 0
    private var index = 0

    init(_ json: [UInt8]) { self.json = json }

    func animation() -> (layers: [LottieLayer], assets: [String: [LottieLayer]]) {
        var layers: [LottieLayer] = [], assets: [String: [LottieLayer]] = [:]
        members { key in
            if key == "layers" { layers = self.layers() }
            guard key == "assets" else { return }
            items {
                var id: String?, inner: [LottieLayer] = []
                members { key in
                    if key == "id" { id = text() }
                    if key == "layers" { inner = self.layers() }
                }
                if let id { assets[id] = inner }
            }
        }
        return (layers, assets)
    }

    func end(of start: Int) -> Int {
        index = start
        skip()
        return index
    }

    private func layers() -> [LottieLayer] {
        var layers: [LottieLayer] = []
        items {
            var layer = LottieLayer()
            members { key in
                switch key {
                case "ty": layer.kind = Double(text()).flatMap { Int(exactly: $0) }
                case "nm": layer.name = string()
                case "refId": layer.asset = text()
                case "shapes": layer.shapes = shapes()
                default: break
                }
            }
            layers.append(layer)
        }
        return layers
    }

    private func shapes() -> [LottieShape] {
        var shapes: [LottieShape] = []
        items {
            var shape = LottieShape()
            members { key in
                switch key {
                case "ty": shape.kind = string()
                case "nm": shape.name = string()
                case "c": shape.color = index
                case "it": shape.shapes = self.shapes()
                default: break
                }
            }
            shapes.append(shape)
        }
        return shapes
    }

    private func members(_ read: (String) -> Void) {
        list(from: "{", to: "}") {
            guard next(is: "\"") else { return false }
            let key = text()
            guard next(is: ":") else { return false }
            index += 1
            value { read(key) }
            return true
        }
    }

    private func items(_ read: () -> Void) {
        list(from: "[", to: "]") {
            value(read)
            return true
        }
    }

    private func list(from open: Unicode.Scalar, to close: Unicode.Scalar, _ element: () -> Bool) {
        guard next(is: open) else { return }
        index += 1
        while index < json.count, !next(is: close) {
            guard element() else { return index = json.count }
            if next(is: ",") { index += 1 }
        }
        index += 1
    }

    private func value(_ read: () -> Void) {
        reads += 1
        _ = next(is: ",")
        let start = index
        read()
        guard index == start else { return }
        skip()
        if index == start { index = json.count }
    }

    private func next(is scalar: Unicode.Scalar) -> Bool {
        while index < json.count, [0x20, 0x09, 0x0A, 0x0D].contains(json[index]) { index += 1 }
        return index < json.count && json[index] == UInt8(ascii: scalar)
    }

    private func string() -> String { next(is: "\"") ? text() : "" }

    private func text() -> String {
        _ = next(is: "\"")
        let start = index
        skip()
        let raw = json[min(start, json.count) ..< min(index, json.count)]
        guard raw.first == UInt8(ascii: "\"") else { return String(decoding: raw, as: UTF8.self) }
        guard raw.contains(UInt8(ascii: "\\")) else { return String(decoding: raw.dropFirst().dropLast(), as: UTF8.self) }
        return (try? JSONSerialization.jsonObject(with: Data(raw), options: .fragmentsAllowed)) as? String ?? ""
    }

    private func skip() {
        var depth = 0
        while index < json.count {
            switch json[index] {
            case UInt8(ascii: "\""):
                index += 1
                while index < json.count, json[index] != UInt8(ascii: "\"") { index += json[index] == UInt8(ascii: "\\") ? 2 : 1 }
                index = min(index + 1, json.count)
                if depth == 0 { return }
                continue
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                depth += 1
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                guard depth > 0 else { return }
                depth -= 1
                if depth == 0 { return index += 1 }
            case UInt8(ascii: ","), 0x20, 0x09, 0x0A, 0x0D:
                if depth == 0 { return }
            default:
                break
            }
            index += 1
        }
    }
}

package struct LottieKeyPathColors {
    private struct Visit: Hashable {
        let asset: String
        let depth: Int
    }

    private let reader: LottieReader
    private let layers: [LottieLayer]
    private let assets: [String: [LottieLayer]]
    private var edits: [Int: String] = [:]
    package private(set) var visits = 0
    package var reads: Int { reader.reads }

    package init(_ json: [UInt8]) {
        reader = LottieReader(json)
        (layers, assets) = reader.animation()
    }

    package mutating func apply(_ colors: [LottieColorValue]) -> [UInt8] {
        edits = [:]
        for color in colors {
            guard let path = LottieKeyPath(color.keyPath) else { continue }
            var visited: Set<Visit> = []
            paint(layers, depth: 0, path, #"{"a":0,"k":[\#(color.red),\#(color.green),\#(color.blue),1]}"#, &visited)
        }
        var result: [UInt8] = [], copied = 0
        for (start, color) in edits.sorted(by: { $0.key < $1.key }) {
            result += reader.json[copied ..< start]
            result += color.utf8
            copied = reader.end(of: start)
        }
        return result + reader.json[copied...]
    }

    private mutating func paint(_ layers: [LottieLayer], depth: Int, _ path: LottieKeyPath, _ color: String, _ visited: inout Set<Visit>) {
        for layer in layers {
            visits += 1
            guard let next = path.enter(layer.name, at: depth) else { continue }
            if layer.kind == 4 {
                paint(layer.shapes, depth: next, path, color)
            } else if layer.kind == 0, let inner = assets[layer.asset], visited.insert(Visit(asset: layer.asset, depth: next)).inserted {
                paint(inner, depth: next, path, color, &visited)
            }
        }
    }

    private mutating func paint(_ shapes: [LottieShape], depth: Int, _ path: LottieKeyPath, _ color: String) {
        for shape in shapes {
            visits += 1
            if shape.kind == "gr" {
                if let next = path.enter(shape.name, at: depth) { paint(shape.shapes, depth: next, path, color) }
            } else if shape.kind == "fl" || shape.kind == "st", let old = shape.color, path.selects(shape.name, at: depth) {
                edits[old] = color
            }
        }
    }
}
