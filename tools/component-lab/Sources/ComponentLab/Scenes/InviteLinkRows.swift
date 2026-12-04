import AppKit
import ColorPalette
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit

enum InviteLinkRowsScene: LabScene {
    static let name = "invitelinkrows"
    static let summary = "E-053: eight InviteLinkRowItem rows (a copy of InviteLinkTokenView: ProgressView with FireTimerControl, title, 0.5 s countdown text, 25 pt more button) against the prelude InviteLinkRow in a VStack; timed = every link expires within a day (rings and sparks run, the count text ticks), static = no expiry (disc only); update = the first link gains a joiner. For --perf; the per-row pixels are compared in the app (parity-batch S-071)"

    static let rowCount = 8
    static let width: CGFloat = 560

    struct Link {
        let id: Int
        let title: String
        let expires: Double?
        let start: Double
        var joined: Int
    }

    static func links(timed: Bool, now: Double) -> [Link] {
        (0 ..< rowCount).map { i in
            Link(id: i, title: "Link \(i + 1)", expires: timed ? now + Double(3_600 * (i + 1)) : nil, start: now - 3_600, joined: i * 3)
        }
    }

    static func status(_ link: Link, now: Double) -> String {
        var text = "\(link.joined) joined"
        if let expires = link.expires {
            let left = Int(expires) - Int(now)
            text += " • expires in " + String(format: "%02d:%02d:%02d", left / 3600, left / 60 % 60, left % 60)
        }
        return text
    }

    static func moreIcon(_ color: NSColor) -> CGImage? {
        guard let mask = LabImages.asset("Telegram-Mac/Assets.xcassets/Icon_ChatActionsActive.imageset/ic_more@2x.png") else { return nil }
        return generateImage(NSMakeSize(25, 25), contextGenerator: { size, ctx in
            let rect = NSRect(origin: .zero, size: size)
            ctx.clear(rect)
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: rect)
            ctx.clip(to: rect, mask: mask)
            ctx.clear(rect)
        })
    }

    static func glyph(_ color: NSColor) -> CGImage? {
        guard let image = LabImages.asset("Telegram-Mac/Assets.xcassets/Icon_ExportedInvitation_Link.imageset/link@2x.png") else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2)).precomposed(color)
    }

    static func image(_ name: String, palette: ColorPalette) -> CGImage? {
        switch name {
        case "icon.inviteLinkRowMore": return moreIcon(palette.grayIcon)
        case "icon.inviteLinkGlyph": return glyph(.white)
        case "icon.inviteLinkAccentGlyph": return glyph(palette.underSelectedColor.lightness < 0.5 ? .black : .white)
        default: return nil
        }
    }

    final class Progress: View {
        private let circle = View(frame: NSMakeRect(0, 0, 36, 36))
        private let control = FireTimerControl(frame: NSMakeRect(0, 0, 50, 50))
        private let glyphView = ImageView()

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(circle)
            addSubview(control)
            addSubview(glyphView)
            circle.layer?.cornerRadius = 18
            circle.isEventLess = true
            glyphView.isEventLess = true
            control.isEventLess = true
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layout() {
            super.layout()
            control.center()
            circle.center()
            glyphView.center()
        }

        func update(_ link: Link, palette: ColorPalette) {
            glyphView.image = InviteLinkRowsScene.glyph(link.expires == nil && palette.underSelectedColor.lightness < 0.5 ? .black : .white)
            glyphView.sizeToFit()
            let color: () -> NSColor = { [weak self] in
                let value: NSColor
                if let expires = link.expires {
                    let now = Date().timeIntervalSince1970
                    var progress = CGFloat(1 - (expires.rounded(.down) - now.rounded(.down)) / (expires - link.start))
                    if progress <= 0.5 {
                        progress /= 0.5
                        value = FireTimersScene.blend(palette.greenUI.darker(), palette.peerAvatarOrangeBottom, progress)
                    } else {
                        progress = (progress - 0.5) / 0.5
                        value = FireTimersScene.blend(palette.peerAvatarOrangeBottom, palette.redUI.darker(), progress)
                    }
                } else {
                    value = palette.accent.lighter()
                }
                self?.circle.backgroundColor = value
                self?.control.updateColor(value)
                return value
            }
            if let expires = link.expires {
                control.update(color: color(), timeout: expires - link.start, deadlineTimestamp: expires)
                control.reachedTimeout = { _ = color() }
                control.reachedHalf = { _ = color() }
                control.updateValue = { _ in _ = color() }
                control.isHidden = false
            } else {
                control.stop()
                control.isHidden = true
            }
            _ = color()
        }
    }

    final class Row: Control {
        private let actions = ImageButton()
        private let titleView = TextView()
        private let countView = TextView()
        private let progress = Progress(frame: NSMakeRect(0, 0, 50, 50))
        private var timer: SwiftSignalKit.Timer?

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(actions)
            addSubview(titleView)
            addSubview(countView)
            addSubview(progress)
            layer?.cornerRadius = 10
            titleView.userInteractionEnabled = false
            titleView.isSelectable = false
            countView.userInteractionEnabled = false
            countView.isSelectable = false
            progress.isEventLess = true
            scaleOnClick = true
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            timer?.invalidate()
        }

        override func layout() {
            super.layout()
            actions.setFrameOrigin(NSMakePoint(frame.width - actions.frame.width - 15, focus(actions.frame.size).minY))
            progress.setFrameOrigin(NSMakePoint(7, focus(progress.frame.size).minY))
            titleView.setFrameOrigin(NSMakePoint(65, 9))
            countView.setFrameOrigin(NSMakePoint(65, frame.height - 9 - countView.frame.height))
        }

        func update(_ link: Link, palette: ColorPalette) {
            actions.set(image: InviteLinkRowsScene.moreIcon(palette.grayIcon)!, for: .Normal)
            actions.sizeToFit()
            let width = frame.width
            let updateText: () -> Void = { [weak self] in
                guard let self else { return }
                self.progress.update(link, palette: palette)
                let title = TextViewLayout(.initialize(string: link.title, color: palette.text, font: .medium(.text)), maximumNumberOfLines: 1)
                title.measure(width: width - 110)
                self.titleView.update(title)
                let count = TextViewLayout(.initialize(string: InviteLinkRowsScene.status(link, now: Date().timeIntervalSince1970), color: palette.text, font: .normal(.short)), maximumNumberOfLines: 2)
                count.measure(width: width - 20)
                self.countView.update(count)
                self.needsLayout = true
            }
            timer?.invalidate()
            if link.expires != nil {
                timer = SwiftSignalKit.Timer(timeout: 0.5, repeat: true, completion: updateText, queue: .mainQueue())
                timer?.start()
            } else {
                timer = nil
            }
            updateText()
        }
    }

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var rows: [Row] = []
        var links: [Link] = []
        var palette: ColorPalette?

        func apply() {
            guard let palette else { return }
            for (row, link) in zip(rows, links) { row.update(link, palette: palette) }
        }
    }

    static func legacy(timed: Bool) -> (LabEnv) -> NSView {
        { env in
            let host = Host(frame: NSRect(x: 0, y: 0, width: width, height: CGFloat(rowCount * 54)))
            host.wantsLayer = true
            host.layer?.backgroundColor = env.palette.background.cgColor
            host.palette = env.palette
            host.links = links(timed: timed, now: Date().timeIntervalSince1970)
            for i in 0 ..< rowCount {
                let row = Row(frame: NSRect(x: 0, y: CGFloat(i * 54), width: width, height: 54))
                host.addSubview(row)
                host.rows.append(row)
            }
            host.apply()
            return host
        }
    }

    static func loom(timed: Bool) -> String {
        """
        VStack(spacing: 0) {
            for link in rows key link.id {
                InviteLinkRow(id: "row" + str(link.id), url: link.id, title: link.title, status: status(link), expires: link.expires, start: link.start)
            }
        }.frame(width: \(Int(width))).background(.card)
        """
    }

    static func decls(timed: Bool) -> String {
        """
        import time
        state rows = []
        state now = 0 from time.now(500, \(timed))
        func two(n) = n < 10 ? "0" + str(n) : str(n)
        func clock(left) = two(floor(left / 3600)) + ":" + two(floor(left / 60) % 60) + ":" + two(left % 60)
        func status(link) = str(link.joined) + " joined" + (link.expires != nil ? " • expires in " + clock(floor(link.expires) - floor(now)) : "")
        """
    }

    static func record(_ links: [Link]) -> Value {
        .list(links.map { link in
            .record(["id": .int(link.id), "title": .string(link.title), "expires": link.expires.map { .double($0) } ?? .null, "start": .double(link.start), "joined": .int(link.joined)])
        })
    }

    static func variant(_ name: String, timed: Bool) -> LabVariant {
        let now = Date().timeIntervalSince1970
        var v = LabVariant(name: name, size: NSSize(width: width, height: CGFloat(rowCount * 54)), legacy: legacy(timed: timed), loom: loom(timed: timed), decls: decls(timed: timed))
        v.state = ["rows": record(links(timed: timed, now: now))]
        var bumped = links(timed: timed, now: now)
        bumped[0].joined += 1
        v.perfLoomUpdate = ["rows": record(bumped)]
        v.perfLegacyUpdate = { root in
            guard let host = root as? Host else { return }
            host.links[0].joined += 1
            host.apply()
        }
        return v
    }

    static func variants() -> [LabVariant] {
        [variant("timed", timed: true), variant("static", timed: false)]
    }
}
