import AppKit
import ColorPalette
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI

enum ListsScene: LabScene {
    static let name = "lists"
    static let summary = "A Loom List with the host's structuralAnimation 0.2: inserts, deletes, moves, height changes (K-007)"

    struct Row {
        var id: Int
        var height: CGFloat
    }

    static let size = NSSize(width: 400, height: 760)

    static func color(_ id: Int) -> NSColor {
        let hue = CGFloat((id * 47) % 360) / 360
        let c = NSColor(calibratedHue: hue, saturation: 0.55, brightness: 0.9, alpha: 1).usingColorSpace(.sRGB)!
        let r = (c.redComponent * 255).rounded(), g = (c.greenComponent * 255).rounded(), b = (c.blueComponent * 255).rounded()
        return NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    static func hex(_ id: Int) -> String {
        let c = color(id)
        return String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    static func value(_ rows: [Row]) -> Value {
        .list(rows.map { .record(["id": .int($0.id), "c": .string(hex($0.id)), "h": .double(Double($0.height))]) })
    }

    static let loom = """
    ScrollView {
        List(spacing: 0) {
            for item in items key item.id {
                Rect().fill(item.c).frame(height: item.h).fillWidth()
            }
        }
    }.frame(width: 400, height: 760).background(.card)
    """

    static func variant(_ name: String, before: [Row], after: [Row]) -> LabVariant {
        LabVariant(name: name, size: size, loom: loom, decls: "state items = []", state: ["items": value(before)], animate: .update,
                   perfLoomUpdate: ["items": value(after)],
                   loomSetup: { $0.structuralAnimation = 0.2 })
    }

    static func variants() -> [LabVariant] {
        let base = (0..<15).map { Row(id: $0, height: 44) }
        var insert = base
        insert.insert(Row(id: 100, height: 44), at: 3)
        var insertTop = base
        insertTop.insert(Row(id: 103, height: 44), at: 0)
        var delete = base
        delete.remove(at: 3)
        var move = base
        move.insert(move.remove(at: 2), at: 6)
        var grow = base
        grow[3].height = 88
        var shrink = base
        shrink[3].height = 22
        var mixed = base
        mixed.remove(at: 1)
        mixed.insert(Row(id: 101, height: 44), at: 4)
        mixed.insert(Row(id: 102, height: 44), at: 5)
        let big = (0..<10_000).map { Row(id: $0, height: 44) }
        var bigInsert = big
        bigInsert.insert(Row(id: 100_000, height: 44), at: 3)
        var bigDelete = big
        bigDelete.remove(at: 3)
        var bigGrow = big
        bigGrow[4].height = 88
        return [
            variant("insert", before: base, after: insert),
            variant("insert-top", before: base, after: insertTop),
            variant("delete", before: base, after: delete),
            variant("move", before: base, after: move),
            variant("grow", before: base, after: grow),
            variant("shrink", before: base, after: shrink),
            variant("mixed", before: base, after: mixed),
            variant("insert-10k", before: big, after: bigInsert),
            variant("delete-10k", before: big, after: bigDelete),
            variant("grow-10k", before: big, after: bigGrow),
        ]
    }
}
