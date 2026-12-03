#if DEBUG
import Cocoa
import TGUIKit
import SwiftSignalKit
import ColorPalette
import TelegramTheme
import ThemeSettings
import WidgetUI
import SettingsUI

final class MonochromeLab {
    private enum Kind {
        case board
        case rows
        case crop
        case chatTheme(ColorPalette)
        case picker
    }

    private struct Scene {
        let name: String
        let palette: ColorPalette
        let legacy: Bool
        var kind: Kind = .board
    }

    private let output: String
    private var scenes: [Scene]
    private var window: Window?
    private var keep: [Any] = []

    static func runIfRequested() -> Bool {
        guard let output = ProcessInfo.processInfo.environment["TG_MONO_LAB"] else {
            return false
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        _ = theme.colors
        let lab = MonochromeLab(output: output)
        DispatchQueue.main.async {
            lab.next()
        }
        app.run()
        return true
    }

    private init(output: String) {
        self.output = output
        self.scenes = [
            Scene(name: "before-mono-dark", palette: monochromeDarkPalette, legacy: true),
            Scene(name: "after-mono-dark", palette: monochromeDarkPalette, legacy: false),
            Scene(name: "before-mono-light", palette: monochromePalette, legacy: true),
            Scene(name: "after-mono-light", palette: monochromePalette, legacy: false),
            Scene(name: "before-night", palette: nightAccentPalette, legacy: true),
            Scene(name: "after-night", palette: nightAccentPalette, legacy: false),
            Scene(name: "before-day", palette: dayClassicPalette, legacy: true),
            Scene(name: "after-day", palette: dayClassicPalette, legacy: false),
        ]
        for (name, palette) in [("mono-dark", monochromeDarkPalette), ("mono-light", monochromePalette), ("night", nightAccentPalette)] {
            self.scenes.append(Scene(name: "rows-before-" + name, palette: palette, legacy: true, kind: .rows))
            self.scenes.append(Scene(name: "rows-after-" + name, palette: palette, legacy: false, kind: .rows))
        }
        self.scenes.append(Scene(name: "crop-before-mono-dark", palette: monochromeDarkPalette, legacy: true, kind: .crop))
        self.scenes.append(Scene(name: "crop-after-mono-dark", palette: monochromeDarkPalette, legacy: false, kind: .crop))
        self.scenes.append(Scene(name: "picker-new-mono-dark", palette: monochromeDarkPalette, legacy: false, kind: .picker))
        self.scenes.append(Scene(name: "picker-new-mono-light", palette: monochromePalette, legacy: false, kind: .picker))
        self.scenes.append(Scene(name: "picker-new-night", palette: nightAccentPalette, legacy: false, kind: .picker))
        self.scenes.append(Scene(name: "picker-new-day", palette: dayClassicPalette, legacy: false, kind: .picker))
        let darkChat = nightAccentPalette.withAccentColor(PaletteAccentColor(NSColor(0xa3b1ff), [NSColor(0x5a63c8), NSColor(0x7a6fd6)]))
        let lightChat = dayClassicPalette.withAccentColor(PaletteAccentColor(NSColor(0x6f7cf0), [NSColor(0xdfe3ff)]))
        for (name, palette, chat) in [("mono-dark", monochromeDarkPalette, darkChat), ("mono-light", monochromePalette, lightChat), ("night", nightAccentPalette, darkChat), ("day", dayClassicPalette, lightChat)] {
            self.scenes.append(Scene(name: "chattheme-before-" + name, palette: palette, legacy: true, kind: .chatTheme(chat)))
            self.scenes.append(Scene(name: "chattheme-after-" + name, palette: palette, legacy: false, kind: .chatTheme(chat)))
        }
    }

    private func next() {
        window?.orderOut(nil)
        window = nil
        keep.removeAll()
        guard !scenes.isEmpty else {
            exit(0)
        }
        let scene = scenes.removeFirst()
        try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        telegramUpdateTheme(generateTheme(palette: scene.palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper()), animated: false)
        let size: NSSize
        switch scene.kind {
        case .board:
            size = NSMakeSize(1060, 720)
        case .rows:
            size = NSMakeSize(990, 538)
        case .crop:
            size = NSMakeSize(340, 84)
        case .chatTheme:
            size = NSMakeSize(560, 300)
        case .picker:
            size = NSMakeSize(520, 110)
        }
        let onScreen = ProcessInfo.processInfo.environment["TG_MONO_LAB_ONSCREEN"] != nil
        let origin = onScreen ? NSMakePoint(40, 40) : NSMakePoint(-12000, -12000)
        let window = Window(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = theme.colors.listBackground
        let board = View(frame: NSRect(origin: .zero, size: size))
        board.backgroundColor = theme.colors.listBackground
        window.contentView = board
        self.window = window
        switch scene.kind {
        case .board:
            build(board, scene: scene)
        case .rows:
            buildRows(board, scene: scene)
        case .crop:
            buildCrop(board, scene: scene)
        case let .chatTheme(chat):
            buildChatTheme(board, scene: scene, chatPalette: chat)
        case .picker:
            buildPicker(board, scene: scene)
        }
        if onScreen {
            window.orderBack(nil)
        } else {
            window.orderFrontRegardless()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            self.capture(scene.name)
            self.next()
        }
    }

    private func capture(_ name: String) {
        guard let window = self.window else {
            return
        }
        typealias CaptureFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        if let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW), let symbol = dlsym(handle, "CGWindowListCreateImage") {
            let capture = unsafeBitCast(symbol, to: CaptureFunction.self)
            if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() {
                write(image, name: name)
                return
            }
        }
        guard let layer = window.contentView?.layer else {
            return
        }
        let scale = window.backingScaleFactor
        let size = window.frame.size
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return
        }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        layer.render(in: ctx)
        if let image = ctx.makeImage() {
            write(image, name: name + "-layer")
        }
    }

    private func write(_ image: CGImage, name: String) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output + "/" + name + ".png"))
    }

    private func underSelected(_ scene: Scene) -> NSColor {
        return scene.palette.underSelectedColor
    }

    private func selectedRow(_ scene: Scene) -> NSColor {
        return scene.legacy ? scene.palette.accentSelect : scene.palette.listSelectionBackground
    }

    private func selectedText(_ scene: Scene) -> NSColor {
        return scene.legacy ? scene.palette.underSelectedColor : scene.palette.listSelectionText
    }

    private func selectedGrayText(_ scene: Scene) -> NSColor {
        return scene.legacy ? scene.palette.underSelectedColor : scene.palette.listSelectionGrayText
    }

    private func previousSelectionFill(_ scene: Scene) -> NSColor {
        if scene.palette.parent.isMonochrome {
            return scene.palette.isDark ? NSColor(0x343434) : NSColor(0xe6e6e6)
        }
        return scene.palette.accentSelect
    }

    private struct RowSpec {
        let title: String
        let author: String?
        let preview: String
        let time: String
        let badge: String?
        let muted: Bool
        let avatar: Int
        var premium: Bool = false
        var verified: Bool = false
        var topic: Bool = false
        var miniApp: Bool = false
    }

    private func chatListRow(_ spec: RowSpec, state: Int, scene: Scene, width: CGFloat) -> View {
        let colors = theme.colors
        let row = View(frame: NSMakeRect(0, 0, width, 70))
        row.backgroundColor = colors.background
        let selected = state == 2
        let highlighted = state == 1
        if selected || highlighted {
            let fill: NSColor
            if selected {
                fill = scene.legacy ? previousSelectionFill(scene) : scene.palette.listSelectionBackground
            } else {
                fill = theme.chatList.activeDraggingBackgroundColor
            }
            row.addSubview(box(row.bounds.insetBy(dx: 3, dy: 3), fill, radius: 14))
        }
        let titleColor = selected ? colors.listSelectionText : colors.text
        let authorColor = selected ? colors.listSelectionGrayText : colors.text
        let previewColor: NSColor
        if selected {
            previewColor = scene.legacy && colors.parent.isMonochrome ? colors.underSelectedColor : colors.listSelectionGrayText
        } else {
            previewColor = colors.grayText
        }
        let dateColor = selected ? colors.listSelectionGrayText : colors.grayText
        let avatar = box(NSMakeRect(10, 8, 54, 54), colors.peerColors(spec.avatar).bottom, radius: 27)
        row.addSubview(avatar)
        put(text(String(spec.title.prefix(1)), .white, .medium(20)), avatar, 19, 15)
        let title = text(spec.title, titleColor, .medium(14), width: 200)
        put(title, row, 74, 9)
        var badgeX = 74 + title.frame.width + 4
        if spec.verified || spec.premium {
            let icon = ImageView()
            if spec.verified {
                icon.image = selected ? theme.icons.verifyDialogActive : theme.icons.verifyDialog
            } else {
                icon.image = selected ? theme.icons.premium_account_active : theme.icons.premium_account
            }
            icon.sizeToFit()
            icon.setFrameOrigin(NSMakePoint(badgeX, 9))
            row.addSubview(icon)
            badgeX += icon.frame.width + 2
        }
        if spec.topic {
            let topicColor = selected ? colors.listSelectionText : colors.accent
            let hash = box(NSMakeRect(74, 31, 16, 16), .clear, radius: 8, border: topicColor, borderWidth: 1.5)
            row.addSubview(hash)
            put(text("#", topicColor, .medium(11)), hash, 4, 1)
        }
        if spec.miniApp {
            let inverted = selected && !colors.hasSubtleListSelection
            let label = text("OPEN", inverted ? colors.accentSelect : colors.underSelectedColor, .medium(12))
            let pill = box(NSMakeRect(width - 12 - label.frame.width - 16, 38, label.frame.width + 16, 22), inverted ? colors.underSelectedColor : colors.accent, radius: 11)
            row.addSubview(pill)
            put(label, pill, 8, 3)
        }
        if spec.muted {
            let mute = ImageView(frame: NSMakeRect(badgeX, 11, 14, 14))
            mute.image = selected ? theme.icons.dialogMuteImageSelected : theme.icons.dialogMuteImage
            mute.sizeToFit()
            row.addSubview(mute)
        }
        let date = text(spec.time, dateColor, .normal(12))
        put(date, row, width - 12 - date.frame.width, 11)
        if let author = spec.author {
            put(text(author, authorColor, .normal(13), width: 220), row, 74, 30)
            put(text(spec.preview, previewColor, .normal(13), width: 220), row, 74, 47)
        } else {
            put(text(spec.preview, previewColor, .normal(13), width: 220), row, 74, 31)
        }
        if let badge = spec.badge {
            let background: NSColor
            let foreground: NSColor
            if selected {
                background = scene.legacy && !colors.parent.isMonochrome ? colors.underSelectedColor : theme.chatList.badgeSelectedBackgroundColor
                foreground = scene.legacy && !colors.parent.isMonochrome ? colors.accentSelect : theme.chatList.badgeSelectedTextColor
            } else if spec.muted {
                background = colors.badgeMuted
                foreground = theme.chatList.badgeMutedTextColor
            } else {
                background = colors.badge
                foreground = theme.chatList.badgeTextColor
            }
            let label = text(badge, foreground, .medium(12))
            let pillWidth = max(20, label.frame.width + 12)
            let pill = box(NSMakeRect(width - 12 - pillWidth, 40, pillWidth, 20), background, radius: 10)
            row.addSubview(pill)
            put(label, pill, round((pillWidth - label.frame.width) / 2), 2)
        }
        return row
    }

    private var rowSpecs: [RowSpec] {
        return [
            RowSpec(title: "Комментаторская", author: "Walletbog", preview: "зато 9/11 повторить нельзя", time: "21:04", badge: nil, muted: true, avatar: 4),
            RowSpec(title: "Alice Novak", author: nil, preview: "Sounds good, see you at seven", time: "12:30", badge: "3", muted: false, avatar: 1),
            RowSpec(title: "Muted Channel", author: nil, preview: "A muted channel with unread posts", time: "10:47", badge: "24", muted: true, avatar: 3),
            RowSpec(title: "Verified News", author: nil, preview: "A compact news post with its time", time: "09:30", badge: nil, muted: false, avatar: 5, verified: true),
            RowSpec(title: "Premium Friend", author: nil, preview: "Premium star next to the name", time: "Mon", badge: "1", muted: false, avatar: 6, premium: true),
            RowSpec(title: "Forum Group", author: nil, preview: "    General: topic icon tint", time: "Sun", badge: nil, muted: false, avatar: 0, topic: true),
            RowSpec(title: "Mini App Bot", author: nil, preview: "Opens a mini app", time: "Sat", badge: nil, muted: false, avatar: 2, miniApp: true),
        ]
    }

    private func buildRows(_ board: View, scene: Scene) {
        let colors = theme.colors
        board.backgroundColor = colors.background
        let width: CGFloat = 330
        for (column, label) in ["unselected", "highlighted", "selected"].enumerated() {
            put(text(label, colors.grayText, .normal(11)), board, CGFloat(column) * width + 12, 4)
            for (index, spec) in rowSpecs.enumerated() {
                let row = chatListRow(spec, state: column, scene: scene, width: width)
                row.setFrameOrigin(NSMakePoint(CGFloat(column) * width, 22 + CGFloat(index) * 72))
                board.addSubview(row)
            }
        }
        put(text(scene.name, colors.grayText, .normal(10)), board, 12, 524)
    }

    private func buildCrop(_ board: View, scene: Scene) {
        board.backgroundColor = theme.colors.background
        let row = chatListRow(rowSpecs[0], state: 2, scene: scene, width: 340)
        row.setFrameOrigin(NSMakePoint(0, 7))
        board.addSubview(row)
    }

    private func buildChatTheme(_ board: View, scene: Scene, chatPalette: ColorPalette) {
        let app = theme
        let chat = generateTheme(palette: chatPalette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper())
        let icons = scene.legacy ? app : chat
        board.backgroundColor = chatPalette.chatBackground
        let incoming = box(NSMakeRect(16, 16, 250, 40), chatPalette.bubbleBackground_incoming, radius: 14)
        board.addSubview(incoming)
        put(text("Chat theme over \(scene.palette.name)", chatPalette.textBubble_incoming, .normal(13)), incoming, 12, 11)
        let outgoing = box(NSMakeRect(290, 66, 254, 40), chatPalette.bubbleBackground_outgoing.first ?? chatPalette.accent, radius: 14)
        board.addSubview(outgoing)
        put(text("Send and voice buttons below", chatPalette.textBubble_outgoing, .normal(13)), outgoing, 12, 11)
        for (index, typed) in [true, false].enumerated() {
            let y: CGFloat = 130 + CGFloat(index) * 70
            let field = box(NSMakeRect(60, y, 420, 44), chatPalette.background.withAlphaComponent(0.85), radius: 22, border: chatPalette.border)
            board.addSubview(field)
            let attach = ImageView()
            attach.image = icons.icons.chat_input_attach
            attach.sizeToFit()
            attach.setFrameOrigin(NSMakePoint(12, 22 - attach.frame.height / 2))
            field.addSubview(attach)
            let emoji = ImageView()
            emoji.image = icons.icons.chatEntertainment
            emoji.sizeToFit()
            emoji.setFrameOrigin(NSMakePoint(420 - 12 - emoji.frame.width, 22 - emoji.frame.height / 2))
            field.addSubview(emoji)
            let label = typed ? text("Hello from a themed chat", chatPalette.text, .normal(14)) : text("Message", chatPalette.grayText, .normal(14))
            put(label, field, 48, 13)
            if typed {
                let send = box(NSMakeRect(490, y + 2, 40, 40), chatPalette.accent, radius: 20)
                board.addSubview(send)
                let glyph = ImageView()
                glyph.image = icons.icons.send_message_large
                glyph.sizeToFit()
                glyph.setFrameOrigin(NSMakePoint(20 - glyph.frame.width / 2, 20 - glyph.frame.height / 2))
                send.addSubview(glyph)
            } else {
                let voice = box(NSMakeRect(490, y + 2, 40, 40), chatPalette.background.withAlphaComponent(0.85), radius: 20, border: chatPalette.border)
                board.addSubview(voice)
                let micColor = scene.legacy ? app.colors.text : chatPalette.text
                put(text("🎙︎", micColor, .normal(18)), voice, 11, 9)
            }
        }
        put(text(scene.name, chatPalette.grayText, .normal(10)), board, 12, 284)
    }

    private func buildPicker(_ board: View, scene: Scene) {
        let colors = theme.colors
        board.backgroundColor = colors.background
        let monochrome = colors.isDark ? monochromeDarkPalette : monochromePalette
        let palettes = MonochromeThemeIntro.ordered([dayClassicPalette, whitePalette, nightAccentPalette, systemPalette, monochrome], pending: true, isMonochrome: { $0.parent.isMonochrome })
        for (index, palette) in palettes.enumerated() {
            let x = CGFloat(index) * 100 + 10
            let card = box(NSMakeRect(x, 10, 80, 55), colors.grayBackground, radius: 10, border: colors.border)
            card.layer?.masksToBounds = true
            board.addSubview(card)
            let image = View(frame: card.bounds.insetBy(dx: 1, dy: 1))
            image.layer?.cornerRadius = 9
            image.layer?.masksToBounds = true
            image.layer?.contentsGravity = .resizeAspectFill
            card.addSubview(image)
            let disposable = (generateChatThemeThumb(palette: palette, bubbled: false, backgroundMode: .color(color: palette.chatBackground)) |> deliverOnMainQueue).start(next: { cgImage in
                image.layer?.contents = cgImage
            })
            keep.append(disposable)
            if palette.parent.isMonochrome {
                let badge = ImageView()
                badge.image = generateTextIcon_NewBadge(bgColor: colors.accent, textColor: colors.underSelectedColor)
                badge.sizeToFit()
                badge.setFrameOrigin(NSMakePoint(x + 80 - badge.frame.width - 4, 14))
                board.addSubview(badge)
            }
            let title = text(localizedString("AppearanceSettings.ColorTheme.\(palette.name)"), colors.text, .normal(12), width: 80)
            put(title, board, x + 40 - title.frame.width / 2, 72)
        }
    }

    private func panelFill(_ scene: Scene) -> NSColor {
        if scene.legacy || !scene.palette.isDark {
            return scene.palette.background
        }
        return scene.palette.elevatedBackground
    }

    private func text(_ string: String, _ color: NSColor, _ font: NSFont, width: CGFloat = 400) -> TextView {
        let view = TextView()
        view.userInteractionEnabled = false
        view.isSelectable = false
        let layout = TextViewLayout(.initialize(string: string, color: color, font: font), maximumNumberOfLines: 3)
        layout.measure(width: width)
        view.update(layout)
        return view
    }

    @discardableResult
    private func put(_ view: NSView, _ parent: NSView, _ x: CGFloat, _ y: CGFloat) -> NSView {
        view.setFrameOrigin(NSMakePoint(x, y))
        parent.addSubview(view)
        return view
    }

    private func box(_ frame: NSRect, _ color: NSColor, radius: CGFloat = 0, border: NSColor? = nil, borderWidth: CGFloat = 1) -> View {
        let view = View(frame: frame)
        view.backgroundColor = color
        view.layer?.cornerRadius = radius
        if let border {
            view.layer?.borderColor = border.cgColor
            view.layer?.borderWidth = borderWidth
        }
        return view
    }

    private func build(_ board: View, scene: Scene) {
        let colors = theme.colors
        buildChatList(board, scene: scene)
        let chat = box(NSMakeRect(320, 0, 400, 720), colors.chatBackground)
        board.addSubview(chat)
        board.addSubview(box(NSMakeRect(320, 0, 1, 720), colors.border))
        buildChat(chat, scene: scene)
        buildSide(board, scene: scene)
        put(text(scene.name, colors.grayText, .normal(11)), board, 330, 700)
    }

    private func buildChatList(_ board: View, scene: Scene) {
        let colors = theme.colors
        let list = box(NSMakeRect(0, 0, 320, 720), colors.background)
        board.addSubview(list)
        let search = box(NSMakeRect(12, 12, 296, 30), colors.grayBackground, radius: 10)
        list.addSubview(search)
        put(text("Search", colors.grayText, .normal(13)), search, 12, 7)

        let rows: [(String, String, String, String?, Int)] = [
            ("Monochrome Design", "Pinned: the palette is computed in OKLCH", "12:41", nil, 0),
            ("Alice Novak", "Sounds good, see you at seven", "12:30", "3", 1),
            ("Selected Chat", "This row is selected", "11:05", "1", 2),
            ("Muted Channel", "A muted channel with unread posts", "10:47", "24", 3),
            ("Hovered Chat", "The pointer is over this row", "09:12", nil, 4),
            ("Archived Chats", "Old Group, Another Channel", "Mon", "7", 5),
        ]
        for (index, row) in rows.enumerated() {
            let y = CGFloat(54 + index * 64)
            let selected = index == 2
            let hovered = index == 4
            let muted = index == 3 || index == 5
            let background: NSColor = selected ? selectedRow(scene) : (hovered ? colors.grayHighlight : colors.background)
            let rowView = box(NSMakeRect(0, y, 320, 64), background)
            list.addSubview(rowView)
            let avatarColors = colors.peerColors(row.4)
            let avatar = box(NSMakeRect(10, 8, 48, 48), avatarColors.bottom, radius: 24)
            rowView.addSubview(avatar)
            put(text(String(row.0.prefix(1)), .white, .medium(18)), avatar, 17, 13)
            let primary = selected ? selectedText(scene) : colors.text
            let secondary = selected ? selectedGrayText(scene) : colors.grayText
            put(text(row.0, primary, .medium(13), width: 180), rowView, 68, 10)
            put(text(row.1, secondary, .normal(13), width: 200), rowView, 68, 32)
            put(text(row.2, secondary, .normal(12)), rowView, 276, 11)
            if let badge = row.3 {
                let badgeBackground: NSColor
                let badgeText: NSColor
                if selected {
                    badgeBackground = scene.legacy ? colors.underSelectedColor : theme.chatList.badgeSelectedBackgroundColor
                    badgeText = scene.legacy ? colors.accentSelect : theme.chatList.badgeSelectedTextColor
                } else if muted {
                    badgeBackground = colors.badgeMuted
                    badgeText = colors.text
                } else {
                    badgeBackground = colors.badge
                    badgeText = colors.background
                }
                let label = text(badge, badgeText, .medium(12))
                let width = max(20, label.frame.width + 12)
                let pill = box(NSMakeRect(310 - width, 34, width, 20), badgeBackground, radius: 10)
                rowView.addSubview(pill)
                put(label, pill, round((width - label.frame.width) / 2), 2)
            }
            if index == 0 {
                put(text("PINNED", colors.grayText, .medium(9)), rowView, 270, 38)
            }
            if !selected && index < rows.count - 1 {
                rowView.addSubview(box(NSMakeRect(68, 63, 252, 1), colors.border))
            }
        }
    }

    private func buildChat(_ chat: View, scene: Scene) {
        let colors = theme.colors
        let header = box(NSMakeRect(0, 0, 400, 50), colors.background)
        chat.addSubview(header)
        header.addSubview(box(NSMakeRect(0, 49, 400, 1), colors.border))
        put(text("Monochrome Design", colors.text, .medium(13)), header, 16, 8)
        put(text("3 members, 1 online", colors.grayText, .normal(12)), header, 16, 27)

        let pillText = text("November 19", theme.chatServiceItemTextColor, .medium(12))
        let pill = box(NSMakeRect(200 - (pillText.frame.width + 20) / 2, 62, pillText.frame.width + 20, 22), theme.chatServiceItemColor, radius: 11)
        chat.addSubview(pill)
        put(pillText, pill, 10, 3)

        let incoming = box(NSMakeRect(14, 96, 280, 110), colors.bubbleBackground_incoming, radius: 14, border: colors.bubbleBorder_incoming)
        chat.addSubview(incoming)
        put(text("Alice Novak", colors.chatReplyTitleBubble_incoming, .medium(13)), incoming, 12, 8)
        let quote = box(NSMakeRect(12, 28, 256, 38), colors.chatReplyTitleBubble_incoming.withAlphaComponent(0.1), radius: 4)
        incoming.addSubview(quote)
        quote.addSubview(box(NSMakeRect(0, 0, 3, 38), colors.chatReplyTitleBubble_incoming))
        put(text("You", colors.chatReplyTitleBubble_incoming, .medium(12)), quote, 9, 3)
        put(text("Is the new palette ready?", colors.chatReplyTextDisabledBubble_incoming, .normal(12)), quote, 9, 19)
        put(text("Yes, see telegram.org/mono for the table", colors.textBubble_incoming, .normal(13), width: 256), incoming, 12, 72)
        put(text("12:40", colors.grayTextBubble_incoming, .normal(11)), incoming, 240, 90)

        let outgoing = box(NSMakeRect(96, 218, 290, 112), colors.bubbleBackground_outgoing.first ?? colors.accent, radius: 14, border: colors.bubbleBorder_outgoing)
        chat.addSubview(outgoing)
        put(text("Here is the token map:", colors.textBubble_outgoing, .normal(13)), outgoing, 12, 8)
        let code = box(NSMakeRect(12, 30, 266, 50), colors.monospacedPreBubble_outgoing.withAlphaComponent(0.08), radius: 6)
        outgoing.addSubview(code)
        put(text("let L = 0.925\nlet bg = oklch(0.225 0 0)", colors.monospacedPreBubble_outgoing, .code(12), width: 250), code, 8, 6)
        put(text("12:41", colors.grayTextBubble_outgoing, .normal(11)), outgoing, 232, 90)
        put(text("✓✓", colors.accentIconBubble_outgoing, .normal(11)), outgoing, 264, 90)

        let service = text("Alice joined the group", theme.chatServiceItemTextColor, .medium(12))
        let servicePill = box(NSMakeRect(200 - (service.frame.width + 20) / 2, 342, service.frame.width + 20, 22), theme.chatServiceItemColor, radius: 11)
        chat.addSubview(servicePill)
        put(service, servicePill, 10, 3)

        let incoming2 = box(NSMakeRect(14, 376, 240, 58), colors.bubbleBackground_incoming, radius: 14, border: colors.bubbleBorder_incoming)
        chat.addSubview(incoming2)
        put(text("Selected text in a message", colors.textBubble_incoming, .normal(13)), incoming2, 12, 8)
        incoming2.addSubview(box(NSMakeRect(12, 30, 90, 18), colors.selectTextBubble_incoming, radius: 3))
        put(text("highlighted", colors.textBubble_incoming, .normal(13)), incoming2, 14, 30)
        put(text("12:42", colors.grayTextBubble_incoming, .normal(11)), incoming2, 200, 36)

        let reactions = box(NSMakeRect(14, 440, 64, 26), colors.accent.withAlphaComponent(0.1), radius: 13)
        chat.addSubview(reactions)
        put(text("👍 12", colors.accent, .medium(12)), reactions, 12, 5)
        let reacted = box(NSMakeRect(84, 440, 64, 26), colors.accent, radius: 13)
        chat.addSubview(reacted)
        put(text("❤️ 3", underSelected(scene), .medium(12)), reacted, 14, 5)

        let input = box(NSMakeRect(0, 660, 400, 60), colors.background)
        chat.addSubview(input)
        input.addSubview(box(NSMakeRect(0, 0, 400, 1), colors.border))
        put(text("Write a message...", colors.grayText, .normal(13)), input, 52, 21)
        put(text("📎", colors.grayIcon, .normal(16)), input, 16, 18)
        let send = box(NSMakeRect(356, 15, 30, 30), colors.accent, radius: 15)
        input.addSubview(send)
        put(text("↑", underSelected(scene), .medium(15)), send, 10, 5)
        buildMentions(chat, scene: scene)
    }

    private func buildMentions(_ chat: View, scene: Scene) {
        let colors = theme.colors
        let peers: [(String, String)] = [("Alice Novak", "@alice"), ("Boris Lee", "@boris"), ("Carmen Diaz", "@carmen"), ("Dmitry Orlov", "@dmitry")]
        let rowHeight: CGFloat = 42
        let height = rowHeight * CGFloat(peers.count)
        let rim = colors.isDark ? NSColor.white.withAlphaComponent(0.10) : NSColor.black.withAlphaComponent(0.04)
        let panel = box(NSMakeRect(10, 650 - height, 380, height), panelFill(scene), radius: 20, border: rim)
        panel.layer?.masksToBounds = true
        panel.layer?.shadowColor = NSColor.black.cgColor
        panel.layer?.shadowOpacity = 0.12
        panel.layer?.shadowRadius = 8
        chat.addSubview(panel)
        for (index, peer) in peers.enumerated() {
            let selected = index == 1
            let row = box(NSMakeRect(0, CGFloat(index) * rowHeight, 380, rowHeight), selected ? selectedRow(scene) : .clear)
            panel.addSubview(row)
            let avatar = box(NSMakeRect(10, 6, 30, 30), colors.peerColors(index + 2).bottom, radius: 15)
            row.addSubview(avatar)
            put(text(String(peer.0.prefix(1)), .white, .medium(13)), avatar, 10, 7)
            let name = text(peer.0, selected ? selectedText(scene) : colors.text, .normal(13))
            put(name, row, 50, 12)
            put(text(peer.1, selected ? selectedGrayText(scene) : colors.grayText, .normal(13)), row, 58 + name.frame.width, 12)
            let nextSelected = index + 1 == 1
            if index < peers.count - 1, !selected, !nextSelected {
                row.addSubview(box(NSMakeRect(50, rowHeight - 1, 330, 1), colors.border))
            }
        }
    }

    private func buildSide(_ board: View, scene: Scene) {
        let colors = theme.colors
        let side = box(NSMakeRect(720, 0, 340, 720), colors.listBackground)
        board.addSubview(side)
        side.addSubview(box(NSMakeRect(0, 0, 1, 720), colors.border))

        let tipsHost = box(NSMakeRect(10, 10, 320, 330), colors.chatBackground, radius: 12)
        side.addSubview(tipsHost)
        let card = WidgetView<View>(frame: NSMakeRect(10, 6, 300, 318))
        tipsHost.addSubview(card)
        let modes = View(frame: .zero)
        card.dataView = modes
        let isDark = colors.isDark
        let buttons: [WidgetData.Button] = [
            .init(text: { "System" }, selected: { false }, image: { theme.icons.empty_chat_system }, click: {}),
            .init(text: { "Dark" }, selected: { isDark }, image: { isDark ? theme.icons.empty_chat_dark_active : theme.icons.empty_chat_dark }, click: {}),
            .init(text: { "Light" }, selected: { !isDark }, image: { !isDark ? theme.icons.empty_chat_light_active : theme.icons.empty_chat_light }, click: {}),
        ]
        card.update(.init(title: { "Appearance" }, desc: { "You can change these settings in **Appearance**." }, descClick: {}, buttons: buttons, contentHeight: 168))
        card.layout()
        buildModes(modes, scene: scene)

        put(text("APPEARANCE", colors.listGrayText, .normal(12)), side, 34, 356)
        let rows = box(NSMakeRect(20, 378, 300, 176), colors.background, radius: 10)
        side.addSubview(rows)
        let specs: [(String, String?, Bool?, NSColor)] = [
            ("Auto-Night Mode", nil, true, colors.text),
            ("Large Emoji", nil, false, colors.text),
            ("Color Theme", "Monochrome", nil, colors.text),
            ("Log Out", nil, nil, colors.redUI),
        ]
        for (index, spec) in specs.enumerated() {
            let y = CGFloat(index) * 44
            put(text(spec.0, spec.3, .normal(.title)), rows, 14, y + 13)
            if let value = spec.1 {
                put(text(value, colors.grayText, .normal(.title)), rows, 190, y + 13)
            }
            if let on = spec.2 {
                rows.addSubview(box(NSMakeRect(250, y + 13, 36, 20), on ? colors.accent : colors.grayForeground, radius: 10))
            }
            if index < specs.count - 1 {
                rows.addSubview(box(NSMakeRect(14, y + 43, 286, 1), colors.border))
            }
        }
        put(text("Monochrome uses one neutral ramp; only red and green keep a hue.", colors.listGrayText, .normal(12), width: 280), side, 34, 560)

        let primary = box(NSMakeRect(20, 604, 96, 32), colors.accent, radius: 10)
        side.addSubview(primary)
        put(text("Primary", underSelected(scene), .medium(13)), primary, 22, 7)
        let secondary = box(NSMakeRect(122, 604, 96, 32), colors.grayBackground, radius: 10)
        side.addSubview(secondary)
        put(text("Secondary", colors.accent, .medium(13)), secondary, 14, 7)
        let destructive = box(NSMakeRect(224, 604, 96, 32), colors.grayBackground, radius: 10)
        side.addSubview(destructive)
        put(text("Delete", colors.redUI, .medium(13)), destructive, 26, 7)

        let menu = box(NSMakeRect(20, 644, 180, 68), colors.background, radius: 10, border: colors.border)
        side.addSubview(menu)
        menu.addSubview(box(NSMakeRect(4, 4, 172, 26), colors.grayHighlight, radius: 6))
        put(text("Reply", colors.text, .normal(13)), menu, 12, 8)
        menu.addSubview(box(NSMakeRect(0, 33, 180, 1), colors.border))
        put(text("Delete", colors.redUI, .normal(13)), menu, 12, 42)

        let alert = box(NSMakeRect(210, 644, 120, 68), colors.background, radius: 10, border: colors.border)
        side.addSubview(alert)
        put(text("Leave group?", colors.text, .medium(12)), alert, 10, 8)
        put(text("You can rejoin later.", colors.grayText, .normal(11)), alert, 10, 26)
        put(text("Leave", colors.redUI, .medium(12)), alert, 78, 46)
    }

    private func buildModes(_ modes: View, scene: Scene) {
        let colors = theme.colors
        put(text("Chat Mode", colors.text, .medium(13)), modes, 105, 0)
        for (index, bubbled) in [false, true].enumerated() {
            let selected = bubbled
            let container = View(frame: NSMakeRect(index == 0 ? 0 : 130, 26, 140, 112))
            container.layer?.cornerRadius = 20
            container.layer?.borderWidth = selected ? 1.5 : 1
            container.layer?.borderColor = selected ? colors.accent.withAlphaComponent(0.65).cgColor : colors.border.cgColor
            modes.addSubview(container)
            let image = View(frame: container.bounds.insetBy(dx: 4, dy: 4))
            image.layer?.cornerRadius = 16
            image.layer?.masksToBounds = true
            image.layer?.contentsGravity = .resizeAspectFill
            container.addSubview(image)
            let disposable = (generateChatThemeThumb(palette: colors, bubbled: bubbled, backgroundMode: .color(color: colors.chatBackground)) |> deliverOnMainQueue).start(next: { cgImage in
                image.layer?.contents = cgImage
            })
            keep.append(disposable)
            put(text(bubbled ? "Colorful" : "Minimalist", selected ? colors.accent : colors.text, .medium(13)), modes, (index == 0 ? 0 : 130) + 36, 142)
        }
    }
}
#endif
