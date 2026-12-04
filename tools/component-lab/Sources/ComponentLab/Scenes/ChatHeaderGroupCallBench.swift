import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum ChatHeaderGroupCallBench {
    static let size = NSSize(width: 380, height: 40)

    final class Legacy: View {
        let headerView = TextView()
        let membersCountView = DynamicCounterTextView()
        let joinButton = TextButton()
        let avatarsContainer = View(frame: NSMakeRect(0, 0, 25 * 3 + 10, 38))
        let palette: ColorPalette

        init(env: LabEnv) {
            palette = env.palette
            super.init(frame: NSRect(origin: .zero, size: ChatHeaderGroupCallBench.size))
            headerView.userInteractionEnabled = false
            headerView.isSelectable = false
            membersCountView.userInteractionEnabled = false
            addSubview(headerView)
            addSubview(membersCountView)
            addSubview(avatarsContainer)
            addSubview(joinButton)
            avatarsContainer.isEventLess = true
            for index in 0 ..< 3 {
                let avatar = ImageView(frame: NSMakeRect(CGFloat(index) * 24, 0, 38, 38))
                avatar.image = env.images.image("lab.avatar")
                avatar.layer?.zPosition = CGFloat(10 - index)
                avatarsContainer.addSubview(avatar)
            }
            joinButton.set(font: .medium(.text), for: .Normal)
            joinButton.set(text: "Join", for: .Normal)
            joinButton.sizeToFit(NSMakeSize(14, 8), .zero, thatFit: false)
            joinButton.layer?.cornerRadius = joinButton.frame.height / 2
            joinButton.set(color: env.palette.underSelectedColor, for: .Normal)
            joinButton.set(background: env.palette.accent, for: .Normal)
            joinButton.scaleOnClick = true
            let header = TextViewLayout(.initialize(string: "Video Chat", color: env.palette.text, font: .medium(.text)))
            header.measure(width: frame.width - 100)
            headerView.update(header)
            apply(count: 1234, animated: false)
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        func apply(count: Int, animated: Bool) {
            let pretty = "\(count)"
            let value = DynamicCounterTextView.make(for: "\(pretty) participants", count: pretty, font: .normal(.short), textColor: palette.grayText, width: frame.midX)
            membersCountView.update(value, animated: animated)
            membersCountView.change(size: value.size, animated: animated)
            needsLayout = true
        }

        override func layout() {
            super.layout()
            let size = frame.size
            joinButton.frame = joinButton.centerFrameY(x: size.width - joinButton.frame.width - 10)
            avatarsContainer.frame = avatarsContainer.centerFrame()
            headerView.resize(size.width - 100)
            headerView.setFrameOrigin(NSPoint(x: 22, y: size.height / 2 - headerView.frame.height))
            membersCountView.setFrameOrigin(NSPoint(x: 22, y: size.height / 2))
        }
    }

    static let body = """
    ZStack(alignment: .topLeading) {
        ZStack(alignment: .topLeading) {
            Text(panel.title).font(size: 13, weight: .medium).color(.text).lineLimit(1).frame(maxWidth: max(0, width - 100)).margin(leading: 22, top: panel.titleY)
            HStack(spacing: 0) {
                for m, i in panel.members key i {
                    ZStack(alignment: .topLeading) {
                        Text(m.text).font(size: 12).color(.secondary).lineLimit(1).contentTransition(m.digit ? (panel.rollUp ? "pushUp" : "push") : "")
                    }.frame(width: m.w)
                }
            }.margin(leading: 22, top: panel.membersY)
        }.frame(width: width, height: 40).onTap { emit("tap", "join") }
        if width >= 300 {
            for a in panel.avatars key a.key {
                Image("lab.avatar").frame(width: 38, height: 38).margin(leading: a.x, top: 1).transition("springGrow|springShrink").animation(duration: 0.2, curve: "easeInOut")
            }
        }
        if panel.joinShown {
            TextButton(title: panel.join, weight: "medium", color: "accentText", background: "accent", radius: panel.joinHeight / 2, width: panel.joinWidth, height: panel.joinHeight, scale: 1.03)
                .opacity(panel.joinActive ? 1 : 0)
                .animation(duration: 0.2)
                .margin(leading: width - panel.joinWidth - 10, top: panel.joinY)
                .onTap { emit("tap", "join") }
        }
    }.frame(width: width, height: 40)
    """

    static func record(count: Int) -> Value {
        .record([
            "title": .string("Video Chat"), "titleY": .double(4), "members": .list((Array("\(count)").map { .record(["text": .string(String($0)), "digit": .bool(true), "w": .double(7)]) }) + [.record(["text": .string(" participants"), "digit": .bool(false), "w": .double(70)])]), "rollUp": .bool(true), "membersY": .double(20),
            "avatars": .list((0 ..< 3).map { .record(["key": .string("\($0)"), "x": .double(Double(147 + $0 * 24))]) }),
            "joinShown": .bool(true), "joinActive": .bool(true), "join": .string("Join"), "joinWidth": .double(42), "joinHeight": .double(24), "joinY": .double(8),
        ])
    }

    static func variants() -> [LabVariant] {
        [
            LabVariant(
                name: "groupcall",
                size: size,
                legacy: { env in Legacy(env: env) },
                loom: body,
                decls: "state width = 380\nstate panel = nil",
                state: ["width": .double(380), "panel": record(count: 1234)],
                perfLegacyUpdate: { view in (view as? Legacy)?.apply(count: 1235, animated: true); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in (view as? Legacy)?.apply(count: 1234, animated: false); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["panel": record(count: 1235)]
            ),
            LabVariant(
                name: "groupcall-resize",
                size: size,
                legacy: { env in Legacy(env: env) },
                loom: body,
                decls: "state width = 380\nstate panel = nil",
                state: ["width": .double(380), "panel": record(count: 1234)],
                perfLegacyUpdate: { view in view.setFrameSize(NSSize(width: 340, height: 40)); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in view.setFrameSize(NSSize(width: 380, height: 40)); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["width": .double(340)]
            ),
        ]
    }
}
