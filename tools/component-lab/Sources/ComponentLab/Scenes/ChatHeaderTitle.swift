import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum ChatHeaderTitleBench {
    static let size = NSSize(width: 300, height: 40)
    static let title = "Anna Lindqvist"
    static let statuses = ["last seen recently", "online"]

    final class Measure {
        private(set) var string: NSAttributedString?
        private var measured: NSSize?
        private var attributed: CGFloat?

        func update(_ value: NSAttributedString?) {
            if let string, let value, string.isEqual(to: value) { return }
            string = value
            measured = nil
            attributed = nil
        }

        var height: CGFloat {
            if let measured { return measured.height }
            guard let string else { return 0 }
            let layout = TextViewLayout(string, maximumNumberOfLines: 1, truncationType: .end, alignment: .left)
            layout.measure(width: .greatestFiniteMagnitude)
            measured = layout.layoutSize
            return layout.layoutSize.height
        }

        var attributedWidth: CGFloat {
            if let attributed { return attributed }
            let value = string?.size().width ?? 0
            attributed = value
            return value
        }
    }

    final class Legacy: View {
        let avatar = View()
        let titleView = TextView()
        let statusView = TextView()
        var titleNaturalWidth: CGFloat = 0
        var statusNaturalWidth: CGFloat = 0
        var inlineWidth: CGFloat = 0
        let palette: ColorPalette

        init(env: LabEnv) {
            palette = env.palette
            super.init(frame: NSRect(origin: .zero, size: ChatHeaderTitleBench.size))
            avatar.backgroundColor = env.palette.accent
            avatar.layer?.cornerRadius = 16
            for view in [titleView, statusView] {
                view.userInteractionEnabled = false
                view.isSelectable = false
            }
            addSubview(avatar)
            addSubview(titleView)
            addSubview(statusView)
            apply(statuses[0], color: env.palette.grayText)
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        func apply(_ status: String, color: NSColor) {
            let titleString = NSMutableAttributedString()
            titleString.append(.initialize(string: ChatHeaderTitleBench.title, color: palette.text, font: .medium(.title)))
            titleString.addAttribute(.foregroundColor, value: palette.text, range: titleString.range)
            titleString.addAttribute(.font, value: NSFont.medium(.text), range: titleString.range)
            let statusString = NSMutableAttributedString()
            statusString.append(.initialize(string: status, color: color, font: .normal(.text)))
            statusString.addAttribute(.font, value: NSFont.normal(.small), range: statusString.range)
            let titleLayout = TextViewLayout(titleString, maximumNumberOfLines: 1, truncationType: .end, alignment: .left)
            titleLayout.measure(width: .greatestFiniteMagnitude)
            titleNaturalWidth = titleLayout.layoutSize.width
            titleLayout.measure(width: max(60, frame.width - 100))
            titleView.update(titleLayout)
            let attributes = statusString.attributes(at: 0, effectiveRange: nil)
            let statusLayout = TextViewLayout(NSAttributedString(string: status, attributes: attributes), maximumNumberOfLines: 1, truncationType: .end, alignment: .left)
            statusLayout.measure(width: .greatestFiniteMagnitude)
            statusNaturalWidth = statusLayout.layoutSize.width
            statusLayout.measure(width: max(60, frame.width - 100))
            statusView.update(statusLayout)
            needsLayout = true
        }

        override func layout() {
            super.layout()
            let size = frame.size
            inlineWidth = (titleView.textLayout?.attributedString.size().width ?? 0) + (statusView.textLayout?.attributedString.size().width ?? 0)
            avatar.frame = NSRect(x: 4, y: 4, width: 32, height: 32)
            let baseX: CGFloat = 44
            let titleAvailable = max(0, size.width - baseX - 14)
            if let layout = titleView.textLayout, layout.constrainedWidth != titleAvailable {
                layout.measure(width: titleAvailable)
                titleView.update(layout)
            }
            if let layout = statusView.textLayout, layout.constrainedWidth != titleAvailable {
                layout.measure(width: titleAvailable)
                statusView.update(layout)
            }
            let titleSize = titleView.frame.size
            let blockHeight = statusView.frame.height == 0 ? titleSize.height : titleSize.height + 14
            let y = floorToScreenPixels(backingScaleFactor, (size.height - blockHeight) / 2)
            titleView.frame = NSRect(x: baseX, y: y, width: titleSize.width, height: titleSize.height)
            statusView.frame = NSRect(x: baseX, y: y + titleSize.height + 1, width: statusView.frame.width, height: statusView.frame.height)
        }
    }

    static let body = """
    ZStack(alignment: .topLeading) {
        Media("title:avatar").frame(width: panel.avatarW, height: panel.avatarH).margin(leading: 4, top: panel.avatarY)
        Media("title:topic").frame(width: panel.topic ? 30 : 0, height: panel.topic ? 30 : 0).margin(leading: 5, top: 5)
        if panel.lock != "" {
            Image(panel.lock).frame(width: panel.lockW, height: panel.lockH).margin(leading: panel.lockX, top: panel.lockY)
        }
        Media("title:left").frame(width: panel.leftW, height: panel.leftH).margin(leading: panel.baseX, top: panel.leftY)
        HStack(alignment: .top, spacing: 0) {
            Text(panel.title).font(size: 13, weight: .medium).color(panel.titleColor).lineLimit(1).frame(maxWidth: max(0, width - panel.titleX - 14 - panel.rightInset))
            Media("title:right").frame(width: panel.rightW, height: panel.rightH).margin(leading: 2, top: 1)
        }.margin(leading: panel.titleX, top: panel.titleY)
        if panel.statusShown {
            Text(spans: panel.status).font(size: 11).lineLimit(1).frame(maxWidth: max(0, width - panel.baseX - 14)).mask(panel.shimmer ? "shimmer" : "").margin(leading: panel.baseX, top: panel.statusY)
        }
        Media("title:activities").frame(width: panel.activitiesW, height: panel.activitiesH).margin(leading: panel.baseX, top: panel.activitiesY)
    }.frame(width: width, height: 40)
    """

    static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        return String(format: "#%02X%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)), Int(round(c.alphaComponent * 255)))
    }

    static func record(status: String, color: String, titleColor: String, titleY: CGFloat) -> Value {
        .record([
            "title": .string(title), "titleColor": .string(titleColor), "titleX": .double(44), "titleY": .double(Double(titleY)),
            "status": .list([.record(["text": .string(status), "color": .string(color)])]), "statusShown": .bool(true), "statusY": .double(Double(titleY) + 17), "shimmer": .bool(false), "baseX": .double(44),
            "avatarW": .double(32), "avatarH": .double(32), "avatarY": .double(4), "topic": .bool(false),
            "leftW": .double(0), "leftH": .double(0), "leftY": .double(0), "lock": .string(""), "lockX": .double(0), "lockY": .double(0), "lockW": .double(0), "lockH": .double(0),
            "rightW": .double(0), "rightH": .double(0), "rightInset": .double(0), "activitiesW": .double(0), "activitiesH": .double(0), "activitiesY": .double(0),
        ])
    }

    final class LoomSide {
        let titleMeasure = Measure()
        let statusMeasure = Measure()
        var colors: [(NSColor, String)] = []
        let palette: ColorPalette

        init(palette: ColorPalette) {
            self.palette = palette
        }

        func hexCached(_ color: NSColor) -> String {
            if let found = colors.first(where: { $0.0 === color || $0.0 == color }) { return found.1 }
            let value = ChatHeaderTitleBench.hex(color)
            colors.append((color, value))
            return value
        }

        func apply(_ status: String, color: NSColor) -> Value {
            let titleString = NSMutableAttributedString()
            titleString.append(.initialize(string: ChatHeaderTitleBench.title, color: palette.text, font: .medium(.title)))
            titleString.addAttribute(.foregroundColor, value: palette.text, range: titleString.range)
            titleString.addAttribute(.font, value: NSFont.medium(.text), range: titleString.range)
            titleMeasure.update(titleString)
            let statusString = NSMutableAttributedString()
            statusString.append(.initialize(string: status, color: color, font: .normal(.text)))
            var attributes = statusString.attributes(at: 0, effectiveRange: nil)
            attributes[.font] = NSFont.normal(.small)
            statusMeasure.update(NSAttributedString(string: status, attributes: attributes))
            _ = titleMeasure.attributedWidth + statusMeasure.attributedWidth
            let titleHeight = titleMeasure.height
            let y = floor((40 - (titleHeight + 14)) / 2 * 2) / 2
            return ChatHeaderTitleBench.record(status: status, color: hexCached(color), titleColor: hexCached(palette.text), titleY: y)
        }
    }

    static func perfCount() -> Int {
        Int(CommandLine.arguments.last ?? "") ?? 1
    }

    static func variant(palette: ColorPalette) -> LabVariant {
        let sides = (0 ..< perfCount()).map { _ in LoomSide(palette: palette) }
        let initial = sides.first?.apply(statuses[0], color: palette.grayText) ?? .null
        for side in sides.dropFirst() { _ = side.apply(statuses[0], color: palette.grayText) }
        return LabVariant(
            name: "title",
            size: size,
            legacy: { env in Legacy(env: env) },
            loom: body,
            decls: "state width = 300\nstate panel = nil",
            state: ["width": .double(300), "panel": initial],
            perfLegacyUpdate: { view in (view as? Legacy)?.apply(statuses[1], color: palette.accent); view.layoutSubtreeIfNeeded() },
            perfLegacyRevert: { view in (view as? Legacy)?.apply(statuses[0], color: palette.grayText); view.layoutSubtreeIfNeeded() },
            perfLoomAction: { lv in
                var record: Value = .null
                for side in sides { record = side.apply(statuses[1], color: palette.accent) }
                lv.runtime.set("panel", record)
                lv.updateNow()
            }
        )
    }
}
