import AppKit
import Darwin
import LoomCore
import LoomUI

enum RowCensus {
    static var enabled: Bool { ProcessInfo.processInfo.environment["LOOM_ROW_CENSUS"] == "1" }

    static func loomViews(in view: NSView) -> [LoomView] {
        var out: [LoomView] = []
        func walk(_ v: NSView) {
            if let l = v as? LoomView { out.append(l) }
            for s in v.subviews { walk(s) }
        }
        walk(view)
        return out
    }

    private static func objectBytes(_ o: AnyObject) -> Int {
        malloc_size(Unmanaged.passUnretained(o).toOpaque())
    }

    static func report(_ view: NSView, label: String) {
        for loom in loomViews(in: view) {
            guard let scroll = loom.firstScroll() else { continue }
            var lists: [Element] = []
            func findLists(_ e: Element) {
                if e.isLazy { lists.append(e) }
                for c in e.children { findLists(c) }
            }
            findLists(scroll)
            for list in lists {
                var rows = 0
                var elements = 0
                var bytes = 0
                var withLayer = 0
                var leaves = 0
                var kinds: [NodeKind: Int] = [:]
                var shapes: [String: Int] = [:]
                var perRow: [Int] = []
                func shape(_ e: Element) -> String {
                    "\(e.kind.rawValue)(" + e.children.map(shape).joined(separator: ",") + ")"
                }
                func visit(_ e: Element) -> Int {
                    var n = 1
                    elements += 1
                    bytes += objectBytes(e)
                    kinds[e.kind, default: 0] += 1
                    if e.renderObject != nil { withLayer += 1 }
                    if e.children.isEmpty { leaves += 1 }
                    for c in e.children { n += visit(c) }
                    return n
                }
                for row in list.children {
                    rows += 1
                    perRow.append(visit(row))
                    shapes[shape(row), default: 0] += 1
                }
                guard rows > 0 else { continue }
                if ProcessInfo.processInfo.environment["LOOM_ROW_CENSUS_EMPTY"] == "1" {
                    var empty: [String: Int] = [:]
                    var flow: [String: Int] = [:]
                    func path(_ e: Element) -> String {
                        var parts: [String] = []
                        var x: Element? = e
                        while let c = x, let p = c.parent, !p.isLazy {
                            let i = p.children.firstIndex { $0 === c } ?? -1
                            parts.append("\(c.kind)#\(c.node)[\(i)]")
                            x = p
                        }
                        return parts.reversed().joined(separator: ">")
                    }
                    func scan(_ e: Element) {
                        if e.kind == .conditional || e.kind == .forEach || e.kind == .bind || e.kind == .group {
                            let key = path(e)
                            flow[key, default: 0] += 1
                            if e.children.isEmpty { empty[key, default: 0] += 1 }
                        }
                        for c in e.children { scan(c) }
                    }
                    for row in list.children { scan(row) }
                    print("census-empty \(label) emptyTotal=\(empty.values.reduce(0, +)) flowTotal=\(flow.values.reduce(0, +))")
                    for (k, v) in flow.sorted(by: { $0.value > $1.value }).prefix(400) {
                        print("census-flow \(v) empty=\(empty[k] ?? 0) \(k)")
                    }
                }
                perRow.sort()
                let kindText = kinds.sorted { $0.value > $1.value }.prefix(10).map { "\($0.key)=\($0.value)" }.joined(separator: " ")
                print("census \(label) rows=\(rows) elements=\(elements) perRow=\(String(format: "%.1f", Double(elements) / Double(rows))) median=\(perRow[perRow.count / 2]) max=\(perRow.last ?? 0) elementBytes=\(bytes) bytesPerRow=\(bytes / rows) withLayer=\(withLayer) leaves=\(leaves) shapes=\(shapes.count) topShapeRows=\(shapes.values.sorted(by: >).prefix(5).map(String.init).joined(separator: ",")) kinds: \(kindText)")
            }
        }
    }
}
