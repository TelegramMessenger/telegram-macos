import AppKit
import HiddenSpaceUI

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)

typealias WindowCapture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
let windowCapture: WindowCapture? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage").map { unsafeBitCast($0, to: WindowCapture.self) }

func capture(_ window: NSWindow) -> CGImage? {
    if let windowCapture = windowCapture, let image = windowCapture(.null, CGWindowListOption.optionIncludingWindow.rawValue, CGWindowID(window.windowNumber), CGWindowImageOption.bestResolution.union(.boundsIgnoreFraming).rawValue)?.takeRetainedValue() {
        return image
    }
    return nil
}

func label(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.lineBreakMode = .byWordWrapping
    field.maximumNumberOfLines = 0
    return field
}

func filled(_ color: NSColor, radius: CGFloat = 0) -> NSView {
    let view = NSView()
    view.wantsLayer = true
    view.layer?.backgroundColor = color.cgColor
    view.layer?.cornerRadius = radius
    return view
}

struct Palette {
    let sidebar: NSColor
    let chat: NSColor
    let row: NSColor
    let text: NSColor
    let secondary: NSColor
    let accent: NSColor
    let bubble: NSColor
}

let mainPalette = Palette(sidebar: NSColor(white: 0.97, alpha: 1), chat: NSColor(calibratedRed: 0.80, green: 0.87, blue: 0.78, alpha: 1), row: .white, text: .black, secondary: NSColor(white: 0.5, alpha: 1), accent: NSColor(calibratedRed: 0.20, green: 0.55, blue: 0.95, alpha: 1), bubble: .white)
let hiddenPalette = Palette(sidebar: NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 1), chat: NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.09, alpha: 1), row: NSColor(calibratedRed: 0.14, green: 0.15, blue: 0.19, alpha: 1), text: .white, secondary: NSColor(white: 0.6, alpha: 1), accent: NSColor(calibratedRed: 0.42, green: 0.65, blue: 1.0, alpha: 1), bubble: NSColor(calibratedRed: 0.16, green: 0.17, blue: 0.22, alpha: 1))

func makeScreen(frame: NSRect, palette: Palette, chats: [(String, String)], searchText: String?, card: Bool) -> (NSView, NSView) {
    let root = NSView(frame: frame)
    root.autoresizingMask = [.width, .height]
    let sidebar = filled(palette.sidebar)
    sidebar.frame = NSRect(x: 0, y: 0, width: 300, height: frame.height)
    sidebar.autoresizingMask = [.height]
    root.addSubview(sidebar)

    let search = NSTextField(frame: NSRect(x: 12, y: frame.height - 52, width: 276, height: 28))
    search.placeholderString = "Search"
    search.stringValue = searchText ?? ""
    search.bezelStyle = .roundedBezel
    search.autoresizingMask = [.minYMargin]
    sidebar.addSubview(search)

    for (index, chat) in chats.enumerated() {
        let row = filled(palette.row, radius: 8)
        row.frame = NSRect(x: 8, y: frame.height - 120 - CGFloat(index) * 66, width: 284, height: 60)
        row.autoresizingMask = [.minYMargin]
        let avatar = filled(palette.accent.withAlphaComponent(0.25 + 0.1 * CGFloat(index % 5)), radius: 22)
        avatar.frame = NSRect(x: 8, y: 8, width: 44, height: 44)
        row.addSubview(avatar)
        let title = label(chat.0, size: 13, weight: .semibold, color: palette.text)
        title.frame = NSRect(x: 62, y: 32, width: 210, height: 18)
        row.addSubview(title)
        let subtitle = label(chat.1, size: 12, weight: .regular, color: palette.secondary)
        subtitle.frame = NSRect(x: 62, y: 12, width: 210, height: 16)
        row.addSubview(subtitle)
        sidebar.addSubview(row)
    }

    let chat = filled(palette.chat)
    chat.frame = NSRect(x: 300, y: 0, width: frame.width - 300, height: frame.height)
    chat.autoresizingMask = [.width, .height]
    root.addSubview(chat)

    if card {
        let width: CGFloat = 320
        let height: CGFloat = 320
        let cardView = filled(palette.bubble, radius: 20)
        cardView.frame = NSRect(x: (chat.frame.width - width) / 2, y: (chat.frame.height - height) / 2 + 20, width: width, height: height)
        cardView.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        let title = label("Hidden Space", size: 13, weight: .semibold, color: palette.text)
        title.alignment = .center
        title.frame = NSRect(x: 15, y: height - 36, width: width - 30, height: 18)
        cardView.addSubview(title)
        let rows: [(String, String, String)] = [
            ("lock.fill", "Encrypted with your phrase", "Own database, Argon2id + AES-256"),
            ("eye.slash.fill", "Invisible from your main account", "No list, badge, search or Spotlight"),
            ("bell.slash.fill", "Silent while locked", "No notifications, nothing in history"),
            ("door.left.hand.open", "Locks when you leave", "Back to main, sleep or idle"),
        ]
        for (index, row) in rows.enumerated() {
            let y = height - 92 - CGFloat(index) * 50
            let icon = NSImageView(frame: NSRect(x: 20, y: y + 8, width: 22, height: 22))
            if #available(macOS 11.0, *) {
                icon.image = NSImage(systemSymbolName: row.0, accessibilityDescription: nil)
                icon.contentTintColor = palette.accent
            }
            cardView.addSubview(icon)
            let title = label(row.1, size: 13, weight: .medium, color: palette.text)
            title.frame = NSRect(x: 54, y: y + 18, width: width - 70, height: 18)
            cardView.addSubview(title)
            let subtitle = label(row.2, size: 12, weight: .regular, color: palette.secondary)
            subtitle.frame = NSRect(x: 54, y: y, width: width - 70, height: 16)
            cardView.addSubview(subtitle)
        }
        let link = label("How safe is this?", size: 13, weight: .regular, color: palette.accent)
        link.alignment = .center
        link.frame = NSRect(x: 15, y: 18, width: width - 30, height: 18)
        cardView.addSubview(link)
        chat.addSubview(cardView)
    } else {
        for index in 0 ..< 5 {
            let bubble = filled(palette.bubble, radius: 14)
            let incoming = index % 2 == 0
            let bubbleWidth: CGFloat = incoming ? 260 : 220
            bubble.frame = NSRect(x: incoming ? 20 : chat.frame.width - bubbleWidth - 20, y: 80 + CGFloat(index) * 70, width: bubbleWidth, height: 52)
            bubble.autoresizingMask = incoming ? [.maxXMargin] : [.minXMargin]
            chat.addSubview(bubble)
        }
    }
    return (root, search)
}

final class Lab: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 1100, height: 700), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    var frames: [(Double, CGImage)] = []
    var transition: HiddenSpaceRevealTransition?
    var timer: Timer?
    var started: CFTimeInterval = 0
    var revealed = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let content = NSView(frame: window.contentLayoutRect)
        content.wantsLayer = true
        window.contentView = content
        let (main, search) = makeScreen(frame: content.bounds, palette: mainPalette, chats: [("Mom", "See you on Sunday"), ("Work", "Standup moved to 11"), ("Alex", "ok"), ("Football", "Who's in tonight?"), ("Saved Messages", "photo")], searchText: "blue cat jumps", card: false)
        content.addSubview(main)
        window.title = "HiddenSpaceRevealLab"
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if let image = capture(self.window) {
                self.frames.append((-1, image))
            }
            guard let transition = HiddenSpaceRevealTransition(window: self.window, origin: search) else {
                print("transition unavailable")
                NSApp.terminate(nil)
                return
            }
            self.transition = transition
            main.removeFromSuperview()
            let (hidden, _) = makeScreen(frame: content.bounds, palette: hiddenPalette, chats: [("Anna", "the documents are ready"), ("Lawyer", "call me after 6"), ("Notes", "keys: drawer #2")], searchText: nil, card: true)
            content.addSubview(hidden, positioned: .below, relativeTo: content.subviews.first)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                if let image = capture(self.window) {
                    self.frames.append((0, image))
                }
                self.started = CACurrentMediaTime()
                transition.reveal {
                    self.revealed = true
                }
                self.timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { _ in
                    let elapsed = CACurrentMediaTime() - self.started
                    if let image = capture(self.window) {
                        self.frames.append((elapsed, image))
                    }
                    if elapsed > 1.2 {
                        self.timer?.invalidate()
                        self.finish()
                    }
                }
            }
        }
    }

    func finish() {
        print("revealed: \(revealed), frames: \(frames.count), capture: \(windowCapture != nil)")
        let picks = [0, 2, 4, 6, 8, 10, 13, 16, 20, 25].compactMap { index in index < frames.count ? frames[index] : nil }
        guard let first = picks.first?.1 else {
            NSApp.terminate(nil)
            return
        }
        let scale = 0.32
        let cellWidth = Int(Double(first.width) * scale)
        let cellHeight = Int(Double(first.height) * scale)
        let columns = 2
        let rows = (picks.count + columns - 1) / columns
        let sheet = CGContext(data: nil, width: cellWidth * columns, height: cellHeight * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        sheet.setFillColor(NSColor.white.cgColor)
        sheet.fill(CGRect(x: 0, y: 0, width: cellWidth * columns, height: cellHeight * rows))
        for (index, pick) in picks.enumerated() {
            let column = index % columns
            let row = index / columns
            sheet.draw(pick.1, in: CGRect(x: column * cellWidth, y: (rows - 1 - row) * cellHeight, width: cellWidth, height: cellHeight))
        }
        let url = outputDirectory.appendingPathComponent("reveal-sheet.png")
        if let image = sheet.makeImage(), let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
        print("times: \(picks.map { String(format: "%.2f", $0.0) }.joined(separator: " "))")
        print("sheet: \(url.path)")
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let lab = Lab()
app.delegate = lab
app.run()
