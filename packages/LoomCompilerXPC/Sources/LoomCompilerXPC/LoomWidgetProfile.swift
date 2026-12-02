import Foundation
import LoomCore
import LoomUI

public enum LoomWidgetProfile {
    public static let maximumSourceBytes = 64 << 10
    public static let maximumPackageBytes = 256 << 10
    public static let maximumPackageDocuments = 24
    public static let maximumDocumentBytes = 512 << 10
    public static let maximumElements = 2048
    public static let libraries = LoomLibraries.standard.granted(Set([
        LoomStandardLibrary.format, LoomStandardLibrary.text, LoomStandardLibrary.time,
        LoomStandardLibrary.motion, LoomStandardLibrary.p2d, LoomStandardLibrary.g3d
    ].flatMap { $0.functions.map(\.name) }))

    public static func validate(_ document: Document) throws {
        if let violation = libraries.violation(document, trust: .untrusted) {
            throw LoomCompilation.Failure(message: violation)
        }
        guard LoomRuntimeLimits.fitsValueBudget(document.state.map(\.initial)), document.nodes.count <= 1024, document.exprs.count <= 4096, document.actions.count <= 512,
              document.state.count <= 128, document.sources.count <= 12, document.encoded().count <= maximumDocumentBytes else {
            throw LoomCompilation.Failure(message: "Widget exceeds 1024 views, 4096 expressions, 512 actions, 128 slots, 12 sources or 512 KiB compiled")
        }
        if let violation = LoomSandboxViews.violation(document, profile: .widget) {
            throw LoomCompilation.Failure(message: violation)
        }
        guard document.vectors.isEmpty, document.nodes.allSatisfy({ node in
            node.props.allSatisfy { prop in
                switch prop.key {
                case .game:
                    return admitsGameArt(prop, document)
                case .particles:
                    guard case let .constant(.record(fields)) = prop.value else { return false }
                    let maximums = ["size": 32.0, "lifetime": 5, "lifetimeRange": 2, "birthRate": 100]
                    return fields["engine"] == nil && fields["file"] == nil && fields["image"] == nil && fields["cells"] == nil &&
                        fields.allSatisfy { key, value in
                            guard let number = value.asDouble else { return maximums[key] == nil }
                            return number.isFinite && abs(number) <= (maximums[key] ?? 1000)
                        }
                case .image where node.kind == .particles:
                    return false
                case .node3d:
                    switch prop.value {
                    case let .constant(.record(fields)): return fields["asset"] == nil && fields["kind"]?.asString != "model"
                    case let .expr(index):
                        guard document.exprs.indices.contains(Int(index)), case let .makeRecord(shape)? = document.exprs[Int(index)].code.last else { return false }
                        return !shape.keys.contains("asset")
                    default: return false
                    }
                default: return true
                }
            }
        }) else { throw LoomCompilation.Failure(message: "Widget uses an unsupported view, effect or asset. Use procedural game art and SF Symbols.") }
        let emitters = document.nodes.indices.filter {
            document.nodes[$0].kind == .particles || document.nodes[$0].prop(.particles) != nil
        }
        let maps = document.nodes.indices.filter { asset("map", document.nodes[$0].prop(.game), document) != nil }
        if !emitters.isEmpty || !maps.isEmpty {
            var repeated = Set<Int>()
            var pending = document.nodes.filter { $0.kind == .forEach || $0.kind == .list }.flatMap { $0.children }
            while let index = pending.popLast(), document.nodes.indices.contains(Int(index)) {
                if repeated.insert(Int(index)).inserted { pending.append(contentsOf: document.nodes[Int(index)].children) }
            }
            guard emitters.count <= 4, maps.count <= 1, repeated.isDisjoint(with: emitters + maps) else {
                throw LoomCompilation.Failure(message: "Use at most four procedural emitters and one tilemap, outside loops")
            }
        }
        func bounded(_ ops: [ActionOp]) -> Bool {
            ops.count <= 128 && ops.allSatisfy {
                switch $0 {
                case let .animate(_, nested), let .timer(_, _, _, _, nested): return bounded(nested)
                case let .ifElse(_, yes, no): return bounded(yes) && bounded(no)
                default: return true
                }
            }
        }
        guard document.actions.allSatisfy({ bounded($0.ops) }) else {
            throw LoomCompilation.Failure(message: "Widget action exceeds 128 operations")
        }
    }

    private static func asset(_ key: String, _ prop: PropValue?, _ document: Document) -> LoomRecord? {
        let kind = key == "sheet" ? "sprite" : "tilemap"
        let other = key == "sheet" ? "map" : "sheet"
        switch prop {
        case let .constant(.record(fields)):
            guard fields["kind"]?.asString == kind, fields[other] == nil, case let .record(record)? = fields[key] else { return nil }
            return record
        case let .expr(index) where document.exprs.indices.contains(Int(index)):
            let code = document.exprs[Int(index)].code
            guard code.count >= 3, case let .push(.string(name)) = code[0], name == kind,
                  case let .makeRecord(shape) = code[code.count - 1], shape.keys.first == "kind", shape.keys.last == key, !shape.keys.contains(other),
                  case let .push(.record(fields)) = code[code.count - 2] else { return nil }
            return fields
        default: return nil
        }
    }

    private static func admitsGameArt(_ prop: Prop, _ document: Document) -> Bool {
        if let sheet = asset("sheet", prop.value, document), case .record? = sheet["pixels"] { return true }
        guard let map = asset("map", prop.value, document),
              let w = map["w"]?.asInt, let h = map["h"]?.asInt, (1...8192).contains(w), (1...(8192 / w)).contains(h),
              (1...16).contains(map["tw"]?.asInt ?? 0), (1...16).contains(map["th"]?.asInt ?? 0),
              let sets = map["tilesets"]?.asList, !sets.isEmpty, let layers = map["layers"]?.asList, layers.count <= 4 else { return false }
        return sets.allSatisfy { value in
            guard case let .record(set) = value, case .record? = set["pixels"] else { return false }
            return true
        }
    }
}
