import Cocoa
import TGUIKit

typealias WindowListCreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

private func registerPlaceholderImages() {
    for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            rect.insetBy(dx: 4, dy: 4).fill()
            return true
        }
        _ = image.setName(name)
    }
}

final class LabButton: View {
    let queryView = SearchQueryMorphView(frame: .zero)
    let searchView = ImageView()
    let chevronView = ImageView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = NSColor(srgbRed: 0.2, green: 0.62, blue: 0.98, alpha: 1)
        layer?.cornerRadius = frameRect.height / 2
        let config = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        searchView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(config)?.precomposed(.white)
        chevronView.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?.withSymbolConfiguration(config)?.precomposed(.white)
        searchView.sizeToFit()
        chevronView.sizeToFit()
        addSubview(searchView)
        addSubview(queryView)
        addSubview(chevronView)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    func set(query: String, animated: Bool) {
        queryView.update(
            prefix: "Search",
            prefixStyle: .init(font: .medium(.header), color: .white),
            query: query,
            queryStyle: .init(font: .normal(.header), color: NSColor.white.withAlphaComponent(0.6)),
            animated: animated
        )
        updateLayout(transition: animated ? .animated(duration: 0.3, curve: .spring) : .immediate)
    }

    override func layout() {
        super.layout()
        updateLayout(transition: .immediate)
    }

    func updateLayout(transition: ContainedViewLayoutTransition) {
        let spacing: CGFloat = 5
        let maxWidth = frame.width - 20 - (searchView.frame.width + spacing) - (chevronView.frame.width + spacing)
        let textSize = NSMakeSize(min(queryView.contentWidth, max(0, maxWidth)), queryView.viewHeight)
        let width = textSize.width + searchView.frame.width + spacing + chevronView.frame.width + spacing
        let center = focus(NSMakeSize(width, frame.height))
        var x = center.minX
        transition.updateFrame(view: searchView, frame: NSMakeRect(x, floor((frame.height - searchView.frame.height) / 2), searchView.frame.width, searchView.frame.height))
        x += searchView.frame.width + spacing
        transition.updateFrame(view: queryView, frame: NSMakeRect(x, floor((frame.height - textSize.height) / 2), textSize.width, textSize.height))
        queryView.layoutContent(animated: transition.isAnimated)
        x += textSize.width
        transition.updateFrame(view: chevronView, frame: NSMakeRect(x + spacing, floor((frame.height - chevronView.frame.height) / 2), chevronView.frame.width, chevronView.frame.height))
    }
}

final class Lab: NSObject {
    let window: NSWindow
    let button: LabButton
    let reference = TextView()
    let output: URL
    private let capture: WindowListCreateImage?
    private var frames: [(Double, CGImage)] = []
    private let lock = NSLock()
    private var capturing = false
    private let start = CACurrentMediaTime()
    private var marks: [(Double, String)] = []

    init(output: URL) {
        self.output = output
        window = NSWindow(contentRect: NSMakeRect(200, 200, 560, 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        let content = View(frame: NSMakeRect(0, 0, 560, 200))
        content.backgroundColor = NSColor(srgbRed: 0.11, green: 0.14, blue: 0.18, alpha: 1)
        window.contentView = content
        button = LabButton(frame: NSMakeRect(30, 40, 500, 46))
        content.addSubview(button)
        let attr = NSMutableAttributedString()
        attr.append(string: "Search", color: .white, font: .medium(.header))
        attr.append(string: " ")
        attr.append(string: "при", color: NSColor.white.withAlphaComponent(0.6), font: .normal(.header))
        let layout = TextViewLayout(attr, maximumNumberOfLines: 1)
        layout.measure(width: 400)
        reference.update(layout)
        reference.backgroundColor = .clear
        reference.setFrameOrigin(NSMakePoint(30 + 47, 120))
        content.addSubview(reference)
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            capture = unsafeBitCast(symbol, to: WindowListCreateImage.self)
        } else {
            capture = nil
        }
        super.init()
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    }

    func now() -> Double {
        return CACurrentMediaTime() - start
    }

    func run() {
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        button.set(query: "", animated: false)
        capturing = true
        DispatchQueue.global(qos: .userInteractive).async {
            while true {
                self.lock.lock()
                let on = self.capturing
                self.lock.unlock()
                if !on {
                    break
                }
                if let capture = self.capture, let image = capture(.null, 8, UInt32(self.window.windowNumber), 1 | 8)?.takeRetainedValue() {
                    let t = self.now()
                    self.lock.lock()
                    self.frames.append((t, image))
                    self.lock.unlock()
                }
                usleep(8000)
            }
        }
        var steps: [(Double, String)] = []
        var t = 0.6
        let typed = "привет"
        var current = ""
        for character in typed {
            current.append(character)
            steps.append((t, current))
            t += 0.45
        }
        for _ in 0 ..< 3 {
            current.removeLast()
            steps.append((t, current))
            t += 0.45
        }
        for character in "вет мир" {
            current.append(character)
            steps.append((t, current))
            t += 0.07
        }
        t += 0.6
        for character in " telegram macos global search" {
            current.append(character)
            steps.append((t, current))
            t += 0.06
        }
        t += 0.8
        while !current.isEmpty {
            current.removeLast()
            steps.append((t, current))
            t += 0.03
        }
        t += 0.8
        for (time, value) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + time) {
                self.marks.append((self.now(), value))
                self.button.set(query: value, animated: true)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t) {
            self.finish()
        }
    }

    func finish() {
        lock.lock()
        capturing = false
        let frames = self.frames
        lock.unlock()
        var log = ""
        for (time, value) in marks {
            log += String(format: "%.3f\t%@\n", time, value)
        }
        try? log.write(to: output.appendingPathComponent("marks.txt"), atomically: true, encoding: .utf8)
        for (index, frame) in frames.enumerated() {
            let url = output.appendingPathComponent(String(format: "f%04d_%.3f.png", index, frame.0))
            if let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, frame.1, nil)
                CGImageDestinationFinalize(destination)
            }
        }
        print("frames \(frames.count) -> \(output.path)")
        NSApp.terminate(nil)
    }
}

registerPlaceholderImages()
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory() + "SearchMorphLab")
let lab = Lab(output: output)
DispatchQueue.main.async {
    lab.run()
}
app.run()
