import AppKit
import ColorPalette
import LoomCore
import TGUIKit

enum ChatHeaderPanelsScene: LabScene {
    static let name = "chatheader"
    static let summary = "S-405 chat header panels: copies of the legacy AddContactView / ChatReportView / ShareInfoView / ChatSetBotPhotoView / ChatTranslateHeader (TextButtons sharing the width, a dismiss ImageButton) against the chat.header.actions and chat.header.translate bodies; update = the panel is 40 pt narrower (window resize)"

    static let size = NSSize(width: 380, height: 36)

    struct Button {
        let title: String
        let color: String
        var icon = ""
    }

    final class Legacy: View {
        let buttons: [TextButton]
        let dismiss: ImageButton?
        let areaInset: Bool
        let fullHeight: Bool

        init(env: LabEnv, buttons specs: [Button], dismiss: Bool, areaInset: Bool, fullHeight: Bool) {
            self.areaInset = areaInset
            self.fullHeight = fullHeight
            self.buttons = specs.map { spec in
                let button = TextButton()
                button.autoSizeToFit = false
                let color = ChatHeaderPanelsScene.color(spec.color, env.palette)
                button.style = ControlStyle(font: .normal(.text), foregroundColor: color, backgroundColor: .clear, highlightColor: env.palette.accentSelect)
                if !spec.icon.isEmpty, let image = env.images.image(spec.icon) {
                    button.set(image: image, for: .Normal)
                }
                button.set(text: spec.title, for: .Normal)
                return button
            }
            if dismiss {
                let button = ImageButton()
                button.disableActions()
                if let image = env.images.image("lab.modalClose") {
                    button.set(image: image, for: .Normal)
                }
                _ = button.sizeToFit()
                self.dismiss = button
            } else {
                self.dismiss = nil
            }
            super.init(frame: NSRect(origin: .zero, size: ChatHeaderPanelsScene.size))
            for button in buttons { addSubview(button) }
            if let button = self.dismiss { addSubview(button) }
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            let size = frame.size
            var areaWidth = size.width
            if let dismiss {
                let dismissX = size.width - dismiss.frame.width - 10
                dismiss.frame = dismiss.centerFrameY(x: dismissX)
                if areaInset { areaWidth = max(0, dismissX - 8) }
            }
            let height = fullHeight ? size.height : size.height - .borderSize
            let width = floor(areaWidth / CGFloat(max(buttons.count, 1)))
            for (index, button) in buttons.enumerated() {
                button.frame = NSRect(x: CGFloat(index) * width, y: 0, width: width, height: height)
            }
        }
    }

    final class LegacyTranslate: View {
        let button = TextButton()
        let action = ImageButton()

        init(env: LabEnv, title: String) {
            super.init(frame: NSRect(origin: .zero, size: ChatHeaderPanelsScene.size))
            button.userInteractionEnabled = false
            button.autohighlight = false
            button.isEventLess = true
            button.disableActions()
            button.animates = false
            button.set(font: .normal(.text), for: .Normal)
            button.set(color: env.palette.text, for: .Normal)
            if let image = env.images.image("lab.modalRight") {
                button.set(image: image, for: .Normal)
            }
            button.set(text: title, for: .Normal)
            button.sizeToFit(NSMakeSize(0, 6))
            if let image = env.images.image("lab.modalClose") {
                action.set(image: image, for: .Normal)
            }
            action.sizeToFit(NSZeroSize)
            action.autohighlight = false
            action.scaleOnClick = true
            addSubview(button)
            addSubview(action)
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            button.center()
            action.centerY(x: frame.width - 10 - action.frame.width)
        }
    }

    final class LegacyRequestChat: View {
        let textView = TextView()
        let dismiss = ImageButton()

        init(env: LabEnv, text: String) {
            super.init(frame: NSRect(origin: .zero, size: ChatHeaderPanelsScene.size))
            let attr = NSMutableAttributedString()
            _ = attr.append(string: text, color: env.palette.text, font: .normal(.text))
            attr.detectBoldColorInString(with: .medium(.text))
            textView.update(TextViewLayout(attr))
            textView.userInteractionEnabled = false
            textView.isSelectable = false
            dismiss.disableActions()
            if let image = env.images.image("lab.modalClose") {
                dismiss.set(image: image, for: .Normal)
            }
            _ = dismiss.sizeToFit()
            addSubview(dismiss)
            addSubview(textView)
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            dismiss.frame = dismiss.centerFrameY(x: frame.width - 10 - dismiss.frame.width)
            textView.resize(frame.width - 60)
            textView.frame = textView.centerFrame()
        }
    }

    final class LegacyBotManager: View {
        let avatar = ImageView()
        let setup = ImageButton()
        let textView = TextView()
        let infoView = TextView()
        let stop = TextButton()

        init(env: LabEnv) {
            super.init(frame: NSRect(origin: .zero, size: NSSize(width: 380, height: 40)))
            avatar.image = env.images.image("lab.avatar")
            avatar.setFrameSize(NSMakeSize(30, 30))
            setup.disableActions()
            setup.autohighlight = false
            setup.scaleOnClick = true
            if let image = env.images.image("lab.modalRight") {
                setup.set(image: image, for: .Normal)
            }
            _ = setup.sizeToFit()
            stop.scaleOnClick = true
            stop.autohighlight = false
            textView.update(TextViewLayout(.initialize(string: "Support Bot", color: env.palette.text, font: .medium(.text)), maximumNumberOfLines: 1))
            infoView.update(TextViewLayout(.initialize(string: "bot manages this chat", color: env.palette.grayText, font: .normal(.text)), maximumNumberOfLines: 1))
            stop.set(text: "STOP", for: .Normal)
            stop.set(font: .medium(.text), for: .Normal)
            stop.set(background: env.palette.accent, for: .Normal)
            stop.set(color: env.palette.underSelectedColor, for: .Normal)
            stop.sizeToFit(NSMakeSize(8, 4))
            stop.layer?.cornerRadius = stop.frame.height / 2
            for view in [avatar, setup, textView, infoView, stop] as [NSView] { addSubview(view) }
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            let size = frame.size
            avatar.frame = avatar.centerFrameY(x: 25)
            let setupX = size.width - 10 - setup.frame.width
            setup.frame = setup.centerFrameY(x: setupX)
            let stopX = setupX - 10 - stop.frame.width
            stop.frame = stop.centerFrameY(x: stopX)
            let textX = avatar.frame.maxX + 11
            let textWidth = max(0, stopX - textX - 10)
            textView.resize(textWidth)
            infoView.resize(textWidth)
            textView.setFrameOrigin(NSPoint(x: textX, y: 6))
            infoView.setFrameOrigin(NSPoint(x: textX, y: size.height - infoView.frame.height - 6))
        }
    }

    final class LegacyRemovePaid: View {
        let header = TextView()
        let removeFee = TextButton()

        init(env: LabEnv) {
            super.init(frame: NSRect(origin: .zero, size: NSSize(width: 380, height: 40)))
            let layout = TextViewLayout(.initialize(string: "Anna must pay  10 for each message to you.", color: env.palette.grayText, font: .normal(.text)), alignment: .center)
            layout.measure(width: 380)
            header.update(layout)
            header.userInteractionEnabled = false
            removeFee.scaleOnClick = true
            removeFee.set(text: "Remove Fee", for: .Normal)
            removeFee.set(color: env.palette.text, for: .Normal)
            removeFee.set(font: .medium(.text), for: .Normal)
            removeFee.sizeToFit()
            addSubview(header)
            addSubview(removeFee)
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            header.frame = header.centerFrameX(y: 5)
            removeFee.frame = removeFee.centerFrameX(y: frame.height - removeFee.frame.height - 5)
        }
    }

    final class LegacyPendingRequests: View {
        let dismiss = ImageButton()
        let textView = TextView()
        let avatarsContainer = View(frame: NSMakeRect(0, 0, 90, 30))
        var avatars: [ImageView] = []

        init(env: LabEnv) {
            super.init(frame: NSRect(origin: .zero, size: ChatHeaderPanelsScene.size))
            addSubview(avatarsContainer)
            avatarsContainer.isEventLess = true
            dismiss.disableActions()
            if let image = env.images.image("lab.modalClose") {
                dismiss.set(image: image, for: .Normal)
            }
            _ = dismiss.sizeToFit()
            textView.userInteractionEnabled = false
            textView.isSelectable = false
            let layout = TextViewLayout(.initialize(string: "3 Join Requests", color: env.palette.text, font: .medium(.text)), maximumNumberOfLines: 1)
            layout.measure(width: 320)
            textView.update(layout)
            for index in 0 ..< 3 {
                let avatar = ImageView(frame: NSMakeRect(CGFloat(index) * 27, 0, 30, 30))
                avatar.image = env.images.image("lab.avatar")
                avatar.layer?.zPosition = CGFloat(10 - index)
                avatars.append(avatar)
                avatarsContainer.addSubview(avatar)
            }
            addSubview(dismiss)
            addSubview(textView)
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            let size = frame.size
            dismiss.frame = dismiss.centerFrameY(x: size.width - 10 - dismiss.frame.width)
            textView.resize(size.width - 60 - avatarsContainer.frame.width)
            textView.frame = textView.centerFrame()
            avatarsContainer.frame = avatarsContainer.centerFrameY(x: 10)
            textView.setFrameOrigin(NSPoint(x: max(textView.frame.minX, 30 + CGFloat(avatars.count) * 15), y: textView.frame.minY))
        }
    }

    final class LegacyCluster: View {
        let doneFill = View()
        let buttons: [ImageButton]

        init(env: LabEnv, count: Int) {
            self.buttons = (0 ..< 4).map { _ in
                let button = ImageButton()
                button.userInteractionEnabled = false
                button.autohighlight = false
                if let image = env.images.image("lab.modalClose") {
                    button.set(image: image, for: .Normal)
                }
                button.sizeToFit(NSZeroSize, NSMakeSize(40, 40), thatFit: true)
                return button
            }
            super.init(frame: NSRect(origin: .zero, size: NSSize(width: ChatHeaderPanelsScene.clusterWidth(count), height: 40)))
            doneFill.isEventLess = true
            doneFill.layer?.opacity = 0
            doneFill.backgroundColor = env.palette.accent
            addSubview(doneFill)
            for (index, button) in buttons.enumerated() {
                button.isHidden = index >= count
                addSubview(button)
            }
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            let size = frame.size
            doneFill.layer?.cornerRadius = size.height / 2
            doneFill.frame = bounds
            let visible = buttons.filter { !$0.isHidden }
            let pad = max(0, (size.width - CGFloat(visible.count) * 40) / 2)
            for (index, button) in visible.enumerated() {
                button.frame = NSRect(x: pad + CGFloat(index) * 40, y: 0, width: 40, height: 40)
            }
        }
    }

    final class LegacyBack: ImageButton {
        var images: [CGImage] = []

        func show(_ index: Int) {
            if index < images.count {
                set(image: images[index], for: .Normal)
            }
        }
    }

    static func legacyBack(_ env: LabEnv) -> NSView {
        let button = LegacyBack()
        button.autohighlight = false
        button.scaleOnClick = true
        button.images = ["lab.modalClose", "lab.modalRight"].compactMap { env.images.image($0) }
        button.show(0)
        button.sizeToFit(NSZeroSize, NSMakeSize(40, 40), thatFit: true)
        return button
    }

    static let backBody = """
    ZStack {
        Image(panel.icon).frame(width: panel.w, height: panel.h)
    }.frame(width: 40, height: 40)
        .pressScale(1.03)
        .id("back")
        .accessibility(panel.label, role: "button")
        .onTap { emit("tap", "back") }
    """

    final class LegacyPinnedShell: View {
        let particles = VerticalParticleListControl()
        let container = View()
        let dismiss = ImageButton()

        init(env: LabEnv) {
            super.init(frame: NSRect(origin: .zero, size: NSSize(width: 380, height: 40)))
            particles.frame = NSMakeRect(22, 5, 2, 30)
            particles.foregroundColor = env.palette.text
            particles.update(count: 3, selectedIndex: 1, animated: false)
            dismiss.disableActions()
            if let image = env.images.image("lab.modalClose") {
                dismiss.set(image: image, for: .Normal)
            }
            _ = dismiss.sizeToFit()
            addSubview(dismiss)
            addSubview(container)
            addSubview(particles)
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            let size = frame.size
            container.setFrameSize(NSSize(width: size.width - 70, height: 34))
            container.frame = container.centerFrameY(x: 24)
            dismiss.frame = dismiss.centerFrameY(x: size.width - 10 - dismiss.frame.width)
        }
    }

    static let pinnedBody = """
    ZStack(alignment: .topLeading) {
        Media("pinned:particles").frame(width: 2, height: 30).margin(leading: 22, top: 5)
        Media("pinned:content").frame(width: max(0, width - 70), height: 40).margin(leading: 24)
        Image("lab.modalClose")
            .frame(width: panel.dismissWidth, height: panel.dismissHeight)
            .margin(leading: width - 10 - panel.dismissWidth, top: panel.dismissY)
            .id("dismiss")
            .onTap { emit("tap", "dismiss") }
    }.frame(width: width, height: 40)
        .pressOpacity(1)
        .id("open")
        .onTap { emit("tap", "open") }
        .onMenu { emit("tap", "menu") }
    """

    final class LegacyBotAd: View {
        let adHeaderView = TextView()
        let header = TextView()
        let whatsThis = TextView()
        let text = View()
        let dismiss = ImageButton()

        init(env: LabEnv) {
            super.init(frame: NSRect(origin: .zero, size: NSSize(width: 380, height: 79)))
            let ad = TextViewLayout(.initialize(string: "Ad", color: env.palette.text, font: .medium(.text)))
            ad.measure(width: .greatestFiniteMagnitude)
            adHeaderView.update(ad)
            let what = TextViewLayout(.initialize(string: "what's this?", color: env.palette.text, font: .normal(.small)), alignment: .center)
            what.measure(width: .greatestFiniteMagnitude)
            whatsThis.update(what)
            whatsThis.setFrameSize(NSMakeSize(what.layoutSize.width + 8, what.layoutSize.height + 4))
            whatsThis.layer?.cornerRadius = whatsThis.frame.height / 2
            whatsThis.backgroundColor = env.palette.accent.withAlphaComponent(0.2)
            whatsThis.scaleOnClick = true
            whatsThis.isSelectable = false
            let name = TextViewLayout(.initialize(string: "Reading Club Bot", color: env.palette.text, font: .medium(.text)))
            name.measure(width: 380 - 40 - 2 - what.layoutSize.width - 8)
            header.update(name)
            text.setFrameSize(NSMakeSize(300, 17))
            dismiss.disableActions()
            if let image = env.images.image("lab.modalClose") {
                dismiss.set(image: image, for: .Normal)
            }
            dismiss.sizeToFit(.zero, NSMakeSize(36, 36), thatFit: true)
            for view in [adHeaderView, header, text, whatsThis, dismiss] as [NSView] { addSubview(view) }
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            adHeaderView.setFrameOrigin(NSPoint(x: 20, y: 10))
            header.setFrameOrigin(NSPoint(x: 20, y: adHeaderView.frame.maxY + 4))
            whatsThis.setFrameOrigin(NSPoint(x: adHeaderView.frame.maxX + 5, y: adHeaderView.frame.minY))
            text.setFrameOrigin(NSPoint(x: 20, y: header.frame.maxY + 4))
            dismiss.frame = dismiss.centerFrameY(x: frame.width - 40)
        }
    }

    static let botAdBody = """
    ZStack(alignment: .topLeading) {
        Text(panel.ad).font(size: 13, weight: .medium).color(.text).lineLimit(1).margin(leading: 20, top: 10)
        ZStack {
            Text(panel.what).font(size: 11).color(.text).textAlign(.center).lineLimit(1)
        }.frame(width: panel.whatWidth + 8, height: panel.whatHeight + 4)
            .background(.accent, opacity: 0.2)
            .cornerRadius((panel.whatHeight + 4) / 2)
            .pressScale(1.03)
            .margin(leading: 20 + panel.adWidth + 5, top: 10)
            .id("what")
            .onTap { emit("tap", "menu") }
        Text(panel.header).font(size: 13, weight: .medium).color(.text).frame(maxWidth: panel.headerWidth).margin(leading: 20, top: 10 + panel.adHeight + 4)
        Media("ad:text").frame(width: panel.textWidth, height: panel.textHeight).margin(leading: 20, top: 10 + panel.adHeight + 4 + panel.headerHeight + 4)
        ZStack {
            Image("lab.modalClose").frame(width: 16, height: 16)
        }.frame(width: 36, height: 36)
            .pressScale(1.03)
            .margin(leading: width - 40, top: floor((panel.height - 36) / 2))
            .id("dismiss")
            .onTap { emit("tap", "dismiss") }
    }.frame(width: width, height: panel.height)
        .pressOpacity(1)
        .id("open")
        .onTap { emit("tap", "open") }
        .onMenu { emit("tap", "menu") }
    """

    final class LegacyPromoShell: View {
        let container = View()
        let dismiss = ImageButton()

        init(env: LabEnv) {
            super.init(frame: NSRect(origin: .zero, size: ChatHeaderPanelsScene.size))
            dismiss.disableActions()
            if let image = env.images.image("lab.modalClose") {
                dismiss.set(image: image, for: .Normal)
            }
            _ = dismiss.sizeToFit()
            addSubview(dismiss)
            addSubview(container)
        }

        required init?(coder: NSCoder) { nil }

        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            let size = frame.size
            container.setFrameSize(NSSize(width: size.width - 70, height: 34))
            container.frame = container.centerFrameY(x: 20)
            dismiss.frame = dismiss.centerFrameY(x: size.width - 10 - dismiss.frame.width)
        }
    }

    static let promoBody = """
    ZStack(alignment: .topLeading) {
        Media("promo:content").frame(width: max(0, width - 70), height: 36).margin(leading: 20)
        Image("lab.modalClose")
            .margin(leading: width - 10 - panel.dismissWidth, top: panel.dismissY)
            .id("dismiss")
            .onTap { emit("tap", "dismiss") }
    }.frame(width: width, height: 36)
        .pressOpacity(1)
        .id("open")
        .onTap { emit("tap", "open") }
    """

    static func clusterWidth(_ count: Int) -> CGFloat {
        CGFloat(count) * 40 + (count > 1 ? 8 : 0)
    }

    static func clusterRecord(_ count: Int) -> Value {
        .record(["buttons": .list((0 ..< count).map { i in .record(["id": .string("b\(i)"), "icon": .string("lab.modalClose"), "w": .double(16), "h": .double(16), "label": .string("b\(i)"), "value": .string("")]) }),
                 "done": .bool(false), "duration": .double(0.2)])
    }

    static let clusterBody = """
    ZStack(alignment: .topLeading) {
        Rectangle()
            .frame(width: width, height: 40)
            .background(.accent)
            .cornerRadius(20)
            .opacity(panel.done ? 1 : 0)
            .animation(duration: panel.duration, curve: "easeOut")
            .id("doneFill")
            .accessibility(role: "none")
        HStack(spacing: 0) {
            for b, i in panel.buttons key b.id {
                HStack(spacing: 0) {
                    ZStack {
                        Image(b.icon).frame(width: b.w, height: b.h)
                    }.frame(width: 40, height: 40).offset(x: max(0, (width - count(panel.buttons) * 40) / 2) + i * 40 - floor(i * (width / max(1, count(panel.buttons))))).transition("bounce")
                    Spacer()
                }.frame(width: floor((i + 1) * (width / max(1, count(panel.buttons)))) - floor(i * (width / max(1, count(panel.buttons)))), height: 40)
                    .id(b.id)
                    .accessibility(b.label, role: "button", value: b.value)
                    .onTap { emit("tap", b.id) }
            }
        }
    }.frame(width: width, height: 40)
    """

    static func color(_ name: String, _ palette: ColorPalette) -> NSColor {
        switch name {
        case "red": return palette.redUI
        case "accent": return palette.accent
        default: return palette.text
        }
    }

    static let actionsBody = """
    ZStack(alignment: .topLeading) {
        HStack(spacing: 0) {
            for b in panel.buttons key b.id {
                TextButton(title: b.title, color: b.color, highlightColor: b.color == "text" ? "accentSelect" : b.color, image: b.icon, width: floor(max(0, width - panel.areaInset) / max(1, count(panel.buttons))), height: panel.height)
                    .id(b.id)
                    .onTap { emit("tap", b.id) }
            }
        }
        if panel.dismiss {
            Image("lab.modalClose")
                .margin(leading: width - 10 - panel.dismissWidth, top: panel.dismissY)
                .id("dismiss")
                .onTap { emit("dismiss") }
        }
    }.fillWidth().fillHeight()
    """

    static let translateBody = """
    ZStack(alignment: .topLeading) {
        HStack(spacing: 6) {
            Image("lab.modalRight")
            Text(panel.text).font(size: 13).color(.text).lineLimit(1).textAlign(.center).offset(y: -1)
        }.pixelCenter("round").frame(width: width, height: 36)
            .pressOpacity(0.8)
            .id("translate")
            .onTap { emit("tap", "translate") }
        Image("lab.modalClose")
            .margin(leading: width - 10 - panel.actionsWidth, top: panel.actionsY)
            .pressScale(0.9)
            .id("options")
            .onTap { emit("tap", "menu") }
    }.fillWidth().fillHeight()
    """

    static let requestChatBody = """
    ZStack(alignment: .topLeading) {
        ZStack {
            Text(spans: panel.spans).font(size: 13).color(.text).frame(maxWidth: max(0, width - 60))
        }.pixelCenter("round").frame(width: width, height: 36)
            .pressOpacity(1)
            .id("request")
            .onTap { emit("tap", "request") }
        Image("lab.modalClose")
            .margin(leading: width - 10 - panel.dismissWidth, top: panel.dismissY)
            .id("dismiss")
            .onTap { emit("dismiss") }
    }.fillWidth().fillHeight()
    """

    static let botManagerBody = """
    ZStack(alignment: .topLeading) {
        Image("lab.avatar").frame(width: 30, height: 30).margin(leading: 25, top: 5)
        Text(panel.title).font(size: 13, weight: .medium).color(.text).lineLimit(1).frame(maxWidth: max(0, width - 10 - panel.setupWidth - 10 - panel.stopWidth - 76)).margin(leading: 66, top: 6)
        ZStack(alignment: .bottomLeading) {
            Text(panel.status).font(size: 13).color(.secondary).lineLimit(1).frame(maxWidth: max(0, width - 10 - panel.setupWidth - 10 - panel.stopWidth - 76))
        }.padding(leading: 66, bottom: 6).frame(width: width, height: 40)
        TextButton(title: panel.stop, weight: "medium", color: "accentText", background: "accent", radius: panel.stopHeight / 2, width: panel.stopWidth, height: panel.stopHeight, scale: 1.03)
            .margin(leading: width - 10 - panel.setupWidth - 10 - panel.stopWidth, top: round((40 - panel.stopHeight) / 2))
            .id("stop")
            .onTap { emit("tap", "stop") }
        Image("lab.modalRight")
            .margin(leading: width - 10 - panel.setupWidth, top: panel.setupY)
            .pressScale(1.03)
            .id("setup")
            .onTap { emit("tap", "setup") }
    }.frame(width: width, height: 40)
        .pressOpacity(1)
        .id("manage")
        .onTap { emit("tap", "manage") }
    """

    static let removePaidBody = """
    ZStack(alignment: .topLeading) {
        HStack(spacing: 0) {
            Text(spans: panel.spans).font(size: 13).color(.secondary).textAlign(.center).frame(maxWidth: width)
        }.justify(.center).pixelCenter("round").frame(width: width).margin(top: 5)
        ZStack(alignment: .bottom) {
            TextButton(title: "Remove Fee", weight: "medium", color: "text", scale: 1.03)
                .id("removeFee")
                .onTap { emit("tap", "removeFee") }
        }.pixelCenter("round").padding(bottom: 5).frame(width: width, height: 40)
    }.fillWidth().fillHeight()
    """

    static let pendingRequestsBody = """
    ZStack(alignment: .topLeading) {
        for a in panel.avatars key a.name {
            Image("lab.avatar").frame(width: 30, height: 30).margin(leading: 10 + a.x, top: 3)
        }
        HStack(spacing: 0) {
            Text(panel.title).font(size: 13, weight: .medium).color(.text).lineLimit(1).frame(maxWidth: max(0, width - 150))
        }.justify(.start).pixelCenter("round").padding(leading: max(round((width - min(panel.titleWidth, max(0, width - 150))) / 2), 30 + panel.count * 15)).frame(width: width, height: 36)
        Image("lab.modalClose")
            .margin(leading: width - 10 - panel.dismissWidth, top: panel.dismissY)
            .id("dismiss")
            .onTap { emit("tap", "dismiss") }
    }.frame(width: width, height: 36)
        .pressOpacity(1)
        .id("open")
        .onTap { emit("tap", "open") }
    """

    static func record(_ buttons: [Button], dismiss: Bool, areaInset: Bool, height: Double) -> Value {
        .record([
            "buttons": .list(buttons.enumerated().map { i, b in .record(["id": .string("b\(i)"), "title": .string(b.title), "color": .string(b.color), "icon": .string(b.icon)]) }),
            "dismiss": .bool(dismiss), "dismissWidth": .double(16), "dismissY": .double(10),
            "areaInset": .double(areaInset ? 34 : 0), "height": .double(height),
        ])
    }

    static func variant(_ name: String, _ buttons: [Button], dismiss: Bool = true, areaInset: Bool = false, fullHeight: Bool = false) -> LabVariant {
        LabVariant(
            name: name,
            size: size,
            legacy: { env in Legacy(env: env, buttons: buttons, dismiss: dismiss, areaInset: areaInset, fullHeight: fullHeight) },
            loom: actionsBody,
            decls: "state width = 380\nstate panel = nil",
            state: ["width": .double(380), "panel": record(buttons, dismiss: dismiss, areaInset: areaInset, height: fullHeight ? 36 : 35)],
            perfLegacyUpdate: { view in view.setFrameSize(NSSize(width: 340, height: 36)); view.layoutSubtreeIfNeeded() },
            perfLegacyRevert: { view in view.setFrameSize(NSSize(width: 380, height: 36)); view.layoutSubtreeIfNeeded() },
            perfLoomUpdate: ["width": .double(340)]
        )
    }

    static func variants() -> [LabVariant] {
        [
            variant("addcontact", [Button(title: "Add Contact", color: "text"), Button(title: "Block User", color: "red")]),
            variant("report", [Button(title: "Report Spam", color: "red"), Button(title: "Block Bot", color: "red"), Button(title: "Unarchive", color: "text")], areaInset: true),
            variant("shareinfo", [Button(title: "Share My Contact Info", color: "text")], fullHeight: true),
            LabVariant(
                name: "translate",
                size: size,
                legacy: { env in LegacyTranslate(env: env, title: "Translate to English") },
                loom: translateBody,
                decls: "state width = 380\nstate panel = nil",
                state: ["width": .double(380), "panel": .record(["text": .string("Translate to English"), "actionsWidth": .double(16), "actionsY": .double(10)])],
                perfLegacyUpdate: { view in view.setFrameSize(NSSize(width: 340, height: 36)); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in view.setFrameSize(NSSize(width: 380, height: 36)); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["width": .double(340)]
            ),
            LabVariant(
                name: "requestchat",
                size: size,
                legacy: { env in LegacyRequestChat(env: env, text: "**Anna** is an admin of **Book Club**, a group you requested to join.") },
                loom: requestChatBody,
                decls: "state width = 380\nstate panel = nil",
                state: ["width": .double(380), "panel": .record([
                    "spans": .list([.record(["text": .string("Anna"), "weight": .string("medium")]), .record(["text": .string(" is an admin of ")]), .record(["text": .string("Book Club"), "weight": .string("medium")]), .record(["text": .string(", a group you requested to join.")])]),
                    "dismissWidth": .double(16), "dismissY": .double(10)])],
                perfLegacyUpdate: { view in view.setFrameSize(NSSize(width: 340, height: 36)); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in view.setFrameSize(NSSize(width: 380, height: 36)); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["width": .double(340)]
            ),
            LabVariant(
                name: "botmanager",
                size: NSSize(width: 380, height: 40),
                legacy: { env in LegacyBotManager(env: env) },
                loom: botManagerBody,
                decls: "state width = 380\nstate panel = nil",
                state: ["width": .double(380), "panel": .record(["title": .string("Support Bot"), "status": .string("bot manages this chat"), "stop": .string("STOP"), "stopWidth": .double(46), "stopHeight": .double(20), "setupWidth": .double(24), "setupY": .double(8)])],
                perfLegacyUpdate: { view in view.setFrameSize(NSSize(width: 340, height: 40)); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in view.setFrameSize(NSSize(width: 380, height: 40)); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["width": .double(340)]
            ),
            LabVariant(
                name: "removepaid",
                size: NSSize(width: 380, height: 40),
                legacy: { env in LegacyRemovePaid(env: env) },
                loom: removePaidBody,
                decls: "state width = 380\nstate panel = nil",
                state: ["width": .double(380), "panel": .record(["spans": .list([.record(["text": .string("Anna must pay ")]), .record(["text": .string("🤡"), "image": .string("lab.modalRight")]), .record(["text": .string(" 10 for each message to you.")])])])],
                perfLegacyUpdate: { view in view.setFrameSize(NSSize(width: 340, height: 40)); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in view.setFrameSize(NSSize(width: 380, height: 40)); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["width": .double(340)]
            ),
            LabVariant(
                name: "pendingrequests",
                size: size,
                legacy: { env in LegacyPendingRequests(env: env) },
                loom: pendingRequestsBody,
                decls: "state width = 380\nstate panel = nil",
                state: ["width": .double(380), "panel": .record(["avatars": .list([.record(["name": .string("c"), "x": .double(54)]), .record(["name": .string("b"), "x": .double(27)]), .record(["name": .string("a"), "x": .double(0)])]), "count": .double(3), "title": .string("3 Join Requests"), "titleWidth": .double(98), "dismissWidth": .double(16), "dismissY": .double(10)])],
                perfLegacyUpdate: { view in view.setFrameSize(NSSize(width: 340, height: 36)); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in view.setFrameSize(NSSize(width: 380, height: 36)); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["width": .double(340)]
            ),
            LabVariant(
                name: "pinned",
                size: NSSize(width: 380, height: 40),
                legacy: { env in LegacyPinnedShell(env: env) },
                loom: pinnedBody,
                decls: "state width = 380\nstate panel = nil",
                state: ["width": .double(380), "panel": .record(["dismissWidth": .double(16), "dismissHeight": .double(16), "dismissY": .double(12)])],
                perfLegacyUpdate: { view in view.setFrameSize(NSSize(width: 340, height: 40)); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in view.setFrameSize(NSSize(width: 380, height: 40)); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["width": .double(340)]
            ),
            LabVariant(
                name: "botad",
                size: NSSize(width: 380, height: 79),
                legacy: { env in LegacyBotAd(env: env) },
                loom: botAdBody,
                decls: "state width = 380\nstate panel = nil",
                state: ["width": .double(380), "panel": .record(["ad": .string("Ad"), "adWidth": .double(16), "adHeight": .double(17), "what": .string("what's this?"), "whatWidth": .double(60), "whatHeight": .double(14),
                                                                 "header": .string("Reading Club Bot"), "headerWidth": .double(120), "headerHeight": .double(17), "textWidth": .double(300), "textHeight": .double(17), "height": .double(79)])],
                perfLegacyUpdate: { view in view.setFrameSize(NSSize(width: 340, height: 79)); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in view.setFrameSize(NSSize(width: 380, height: 79)); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["width": .double(340)]
            ),
            LabVariant(
                name: "promo",
                size: size,
                legacy: { env in LegacyPromoShell(env: env) },
                loom: promoBody,
                decls: "state width = 380\nstate panel = nil",
                state: ["width": .double(380), "panel": .record(["dismissWidth": .double(16), "dismissY": .double(10)])],
                perfLegacyUpdate: { view in view.setFrameSize(NSSize(width: 340, height: 36)); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in view.setFrameSize(NSSize(width: 380, height: 36)); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["width": .double(340)]
            ),
            LabVariant(
                name: "back",
                size: NSSize(width: 40, height: 40),
                legacy: { env in legacyBack(env) },
                loom: backBody,
                decls: "state panel = nil",
                state: ["panel": .record(["icon": .string("lab.modalClose"), "w": .double(16), "h": .double(16), "label": .string("Back")])],
                perfLegacyUpdate: { view in (view as? LegacyBack)?.show(1); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in (view as? LegacyBack)?.show(0); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["panel": .record(["icon": .string("lab.modalRight"), "w": .double(16), "h": .double(16), "label": .string("Close")])]
            ),
            LabVariant(
                name: "cluster",
                size: NSSize(width: clusterWidth(3), height: 40),
                legacy: { env in LegacyCluster(env: env, count: 3) },
                loom: clusterBody,
                decls: "state width = 128\nstate panel = nil",
                state: ["width": .double(Double(clusterWidth(3))), "panel": clusterRecord(3)],
                perfLegacyUpdate: { view in (view as? LegacyCluster)?.buttons[2].isHidden = true; view.setFrameSize(NSSize(width: clusterWidth(2), height: 40)); view.layoutSubtreeIfNeeded() },
                perfLegacyRevert: { view in (view as? LegacyCluster)?.buttons[2].isHidden = false; view.setFrameSize(NSSize(width: clusterWidth(3), height: 40)); view.layoutSubtreeIfNeeded() },
                perfLoomUpdate: ["width": .double(Double(clusterWidth(2))), "panel": clusterRecord(2)]
            ),
            variant("setbotphoto", [Button(title: "Set Profile Photo", color: "accent", icon: "lab.modalRight")], dismiss: false),
            ChatHeaderTitleBench.variant(palette: Runner.env(dark: false).palette),
            ChatHeaderSearchBench.variant(),
        ] + ChatHeaderGroupCallBench.variants()
    }
}
