import AppKit
import ColorPalette
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit

final class LabThumbStrip: View {
    let scrollView = HorizontalScrollView()
    let documentView = View()
    var items: [View] = []

    init(frame frameRect: NSRect, count: Int) {
        super.init(frame: frameRect)
        scrollView.frame = bounds
        scrollView.drawsBackground = false
        scrollView.documentView = documentView
        addSubview(scrollView)
        documentView.backgroundColor = .clear
        for i in 0 ..< count {
            let v = View()
            v.backgroundColor = ListsScene.color(i)
            items.append(v)
            documentView.addSubview(v)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    required init(frame frameRect: NSRect) { fatalError() }

    func layoutItems(selected: Int, animated: Bool) {
        let h = frame.height
        var x: CGFloat = 0
        var selectedView: View?
        for (i, v) in items.enumerated() {
            let size = i == selected ? NSMakeSize(h, h) : NSMakeSize(h / 2, h)
            let rect = CGRect(origin: NSMakePoint(x, 0), size: size)
            v._change(size: rect.size, animated: animated, duration: 0.4, timingFunction: .spring)
            v._change(pos: rect.origin, animated: animated, duration: 0.4, timingFunction: .spring)
            x += size.width + 4
            if i == selected { selectedView = v }
        }
        documentView.setFrameSize(x, h)
        if let selectedView {
            scrollView.clipView.scroll(to: NSMakePoint(min(max(selectedView.frame.midX - frame.width / 2, 0), max(documentView.frame.width - frame.width, 0)), 0), animated: animated)
        }
    }
}

enum HorizontalListsScene: LabScene {
    static let name = "hlists"
    static let summary = "A Loom ScrollView(.horizontal) { List(.horizontal) }: still, scrolled, 10k columns, variable widths, animated insert and delete; thumbs: TGUIKit HorizontalScrollView strip vs a Loom ScrollView(reveal:) (K-007)"

    static let size = NSSize(width: 400, height: 80)

    struct Column {
        var id: Int
        var width: CGFloat
    }

    static func value(_ cols: [Column]) -> Value {
        .list(cols.map { .record(["id": .int($0.id), "c": .string(ListsScene.hex($0.id)), "w": .double(Double($0.width))]) })
    }

    static let loom = """
    ScrollView(.horizontal) {
        List(.horizontal, spacing: 0) {
            for item in items key item.id {
                Rect().fill(item.c).frame(width: item.w).fillHeight()
            }
        }
    }.frame(width: 400, height: 80).background(.card)
    """

    static func scrollLoom(_ view: LoomView, to x: CGFloat) {
        func find(_ e: Element) -> Element? {
            if e.kind == .hscroll { return e }
            for c in e.children { if let f = find(c) { return f } }
            return nil
        }
        guard let s = find(view.runtime.root) else { return }
        view.scroll(s, byX: x - s.scrollOffset.x)
    }

    static func still(_ name: String, _ cols: [Column], scroll: CGFloat) -> LabVariant {
        LabVariant(name: name, size: size, loom: loom, decls: "state items = []", state: ["items": value(cols)], inputs: scroll > 0 ? [.change] : [],
                   perfLoomAction: { view in
                       for i in 1...400 { scrollLoom(view, to: CGFloat(i) * 7); view.window?.displayIfNeeded(); CATransaction.flush() }
                   },
                   loomAction: { scrollLoom($0, to: scroll) })
    }

    static func update(_ name: String, before: [Column], after: [Column]) -> LabVariant {
        LabVariant(name: name, size: size, loom: loom, decls: "state items = []", state: ["items": value(before)], animate: .update,
                   perfLoomUpdate: ["items": value(after)],
                   loomSetup: { $0.structuralAnimation = 0.2 })
    }

    static let thumbsSize = NSSize(width: 300, height: 40)

    static func thumbsLoom(_ count: Int) -> String {
        """
        ScrollView(.horizontal, reveal: selected, justify: .center) {
            HStack(spacing: 4) {
                for i in range(\(count)) key i {
                    Rect().fill(colors[i]).frame(width: selected == "t\\(i)" ? 40 : 20, height: 40).id("t\\(i)").animation(mass: 3, stiffness: 1562.5, damping: 625)
                }
            }.padding(trailing: 4)
        }.frame(width: 300, height: 40).background(.card)
        """
    }

    static func thumbs(_ name: String, count: Int, from: Int, to: Int?) -> LabVariant {
        LabVariant(name: name, size: thumbsSize, legacy: { env in
            let root = NSView(frame: NSRect(origin: .zero, size: thumbsSize))
            root.wantsLayer = true
            root.layer?.backgroundColor = env.palette.background.cgColor
            let strip = LabThumbStrip(frame: root.bounds, count: count)
            root.addSubview(strip)
            strip.layoutItems(selected: from, animated: false)
            return root
        }, loom: thumbsLoom(count), decls: "state selected = \"t\(from)\"\nstate colors = [" + (0 ..< count).map { "\"\(ListsScene.hex($0))\"" }.joined(separator: ", ") + "]", animate: to == nil ? nil : .update,
                   perfLegacyUpdate: to.map { to in { root in (root.subviews.first as? LabThumbStrip)?.layoutItems(selected: to, animated: true) } },
                   perfLoomUpdate: to.map { ["selected": .string("t\($0)")] })
    }

    static func variants() -> [LabVariant] {
        let base = (0..<15).map { Column(id: $0, width: 60) }
        let big = (0..<10_000).map { Column(id: $0, width: 60) }
        let mixed = (0..<60).map { Column(id: $0, width: $0 % 3 == 0 ? 96 : 44) }
        var insert = base
        insert.insert(Column(id: 100, width: 60), at: 2)
        var delete = base
        delete.remove(at: 2)
        return [
            still("still", base, scroll: 0),
            still("scrolled", base, scroll: 300),
            still("mixed-widths", mixed, scroll: 520),
            still("far-10k", big, scroll: 60 * 7_000 + 25),
            update("insert", before: base, after: insert),
            update("delete", before: base, after: delete),
            thumbs("thumbs-centre", count: 30, from: 10, to: nil),
            thumbs("thumbs-start", count: 30, from: 1, to: nil),
            thumbs("thumbs-next", count: 30, from: 10, to: 11),
            thumbs("thumbs-jump", count: 30, from: 2, to: 20),
        ]
    }
}
