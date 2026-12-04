import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum ChatHeaderSearchBench {
    static let size = NSSize(width: 500, height: 40)

    final class Legacy: View {
        let field = View()
        let prev = ImageButton()
        let next = ImageButton()
        let cancel = ImageButton()
        let countContainer = View()
        let countView = TextView()
        var countWidth: CGFloat = 0
        let palette: ColorPalette
        let images: LabImages

        init(env: LabEnv) {
            palette = env.palette
            images = env.images
            super.init(frame: NSRect(origin: .zero, size: ChatHeaderSearchBench.size))
            field.backgroundColor = env.palette.grayBackground
            field.layer?.cornerRadius = 10
            for button in [prev, next, cancel] {
                if let image = env.images.image("lab.modalClose") { button.set(image: image, for: .Normal) }
                _ = button.sizeToFit()
                addSubview(button)
            }
            countView.userInteractionEnabled = false
            countView.isSelectable = false
            countContainer.addSubview(countView)
            addSubview(field)
            addSubview(countContainer)
            apply(current: 3, total: 12)
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        func apply(current: Int, total: Int) {
            let widest = TextViewLayout(.initialize(string: "\(total) of \(total)", color: palette.grayText, font: .normal(.text)), maximumNumberOfLines: 1)
            widest.measure(width: .greatestFiniteMagnitude)
            countWidth = ceil(widest.layoutSize.width)
            let layout = TextViewLayout(.initialize(string: "\(current) of \(total)", color: palette.grayText, font: .normal(.text)), maximumNumberOfLines: 1)
            layout.measure(width: .greatestFiniteMagnitude)
            countView.update(layout)
            countView.center()
            prev.isEnabled = current < total
            next.isEnabled = current > 1
            _ = prev.sizeToFit()
            _ = next.sizeToFit()
            needsLayout = true
        }

        override func layout() {
            super.layout()
            let gap: CGFloat = 8
            let accessory = gap * 3 + prev.frame.width + next.frame.width + cancel.frame.width
            let searchWidth = max(0, frame.width - 16 - accessory - countWidth - 8)
            field.frame = NSMakeRect(5, 5, searchWidth, 30)
            prev.frame = prev.centerFrameY(x: field.frame.maxX + gap)
            countContainer.frame = NSMakeRect(prev.frame.maxX + gap, 10, countWidth, 20)
            countView.center()
            next.frame = next.centerFrameY(x: countContainer.frame.maxX + gap)
            cancel.frame = cancel.centerFrameY(x: next.frame.maxX + gap)
        }
    }

    static let body = """
    ZStack(alignment: .topLeading) {
        HStack(alignment: .top, spacing: 8) {
            Media("search:field").frame(width: panel.searchWidth, height: 30).margin(top: 5)
            for b in panel.buttons key b.id {
                if b.id == "count" {
                    ZStack(alignment: .topLeading) {
                        Text(panel.count).font(size: 13).color(.secondary).lineLimit(1).margin(leading: panel.countX, top: panel.countY)
                    }.frame(width: b.w, height: 20).margin(top: 10).opacity(panel.countShown ? 1 : 0).animation(duration: 0.2, curve: "easeOut").contentTransition("fade")
                } else {
                    Image(b.icon).frame(width: b.w, height: b.h).margin(top: b.y).disabled(!b.enabled)
                        .onTap { emit("tap", b.id) }
                }
            }
        }.margin(leading: 5)
    }.frame(width: width, height: 40)
    """

    static func record(current: Int, total: Int) -> Value {
        func button(_ id: String, _ enabled: Bool) -> Value {
            .record(["id": .string(id), "icon": .string("lab.modalClose"), "w": .double(16), "h": .double(16), "y": .double(12), "enabled": .bool(enabled)])
        }
        let countWidth = 52.0
        return .record([
            "searchWidth": .double(500 - 16 - 24 - 48 - countWidth - 8),
            "buttons": .list([button("prev", current < total), .record(["id": .string("count"), "w": .double(countWidth), "h": .double(20)]), button("next", current > 1), button("cancel", true)]),
            "count": .string("\(current) of \(total)"), "countX": .double(4), "countY": .double(2), "countShown": .bool(true),
        ])
    }

    static func variant() -> LabVariant {
        LabVariant(
            name: "search",
            size: size,
            legacy: { env in Legacy(env: env) },
            loom: body,
            decls: "state width = 500\nstate panel = nil",
            state: ["width": .double(500), "panel": record(current: 3, total: 12)],
            perfLegacyUpdate: { view in (view as? Legacy)?.apply(current: 4, total: 12); view.layoutSubtreeIfNeeded() },
            perfLegacyRevert: { view in (view as? Legacy)?.apply(current: 3, total: 12); view.layoutSubtreeIfNeeded() },
            perfLoomUpdate: ["panel": record(current: 4, total: 12)]
        )
    }
}
