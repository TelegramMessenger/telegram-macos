import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI
import TelegramMedia

enum ChatInputRecordingControlsLoom {
    static func motion(_ transition: ContainedViewLayoutTransition) -> Value {
        ChatInputButtonsLoomMotion.value(transition)
    }
}

struct ChatInputWaveformPeaksCache {
    private var cached: (waveform: AudioWaveform, count: Int, values: Value)?

    mutating func peaks(for waveform: AudioWaveform?, width: CGFloat) -> Value {
        guard let waveform, width.isFinite, width > 0, let count = Int(exactly: max(1, floor(width / 3))), count <= 4096 else {
            return .list([])
        }
        if let cached, cached.waveform === waveform, cached.count == count {
            return cached.values
        }
        let values: Value = .list(waveform.peaks(count: count).map { .double(Double($0)) })
        cached = (waveform, count, values)
        return values
    }
}

final class ChatInputRecordingTrimLoomHost {
    struct Layout {
        var size: NSSize
        var isVideo: Bool
        var showsHandles: Bool
        var handleWidth: CGFloat
        var left: CGRect
        var right: CGRect
        var selection: CGRect
        var dimLeft: CGFloat
        var dimRight: CGFloat
        var gripOffset: CGFloat
        var gripY: CGFloat
        var waveFrame: CGRect
        var trim: Range<CGFloat>
    }

    struct Colors {
        var accent: NSColor
        var grip: NSColor
        var dim: NSColor
        var outside: NSColor
        var unplayed: NSColor
        var played: NSColor
    }

    let screen: ChatInputPartScreen
    let container = ChatInputSendLoomHost.Container()
    private var last: Value = .null
    private var lastMotion: Value = .double(0)
    private var lastProgress: Double
    private var peaksCache = ChatInputWaveformPeaksCache()

    init?(context: any AccountContextProtocol, size: NSSize) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.recording.trim", bundle: .module), environment: environment, account: nil, frame: frame, state: [:], libraries: nil, images: nil) else { return nil }
        self.screen = screen
        lastProgress = screen.value(of: "progress")?.asDouble ?? .nan
        container.addSubview(screen.view)
        container.frame = frame
    }

    private static func color(_ color: NSColor) -> Value {
        .string(ChatInputAccessoryLoomContent.color(color))
    }

    func update(layout: Layout, waveform: AudioWaveform?, progress: CGFloat, colors: Colors, transition: ContainedViewLayoutTransition) {
        let frame = NSRect(origin: .zero, size: layout.size)
        if container.frame.size != layout.size {
            container.frame = frame
            screen.view.frame = frame
        }
        let showsWave = waveform != nil
        let value: Value = .record(LoomRecord([
            "w": .double(Double(layout.size.width)),
            "h": .double(Double(layout.size.height)),
            "r": .double(Double(layout.size.height / 2)),
            "video": .bool(layout.isVideo),
            "handles": .bool(layout.showsHandles),
            "hw": .double(Double(layout.handleWidth)),
            "leftX": .double(Double(layout.left.minX)),
            "rightX": .double(Double(layout.right.minX)),
            "selX": .double(Double(layout.selection.minX)),
            "selW": .double(Double(layout.selection.width)),
            "dimL": .double(Double(layout.dimLeft)),
            "dimR": .double(Double(layout.dimRight)),
            "dim": Self.color(colors.dim),
            "accent": Self.color(colors.accent),
            "grip": Self.color(colors.grip),
            "gripOffset": .double(Double(layout.gripOffset)),
            "gripY": .double(Double(layout.gripY)),
            "wave": .bool(showsWave),
            "peaks": showsWave ? peaksCache.peaks(for: waveform, width: layout.waveFrame.width) : .list([]),
            "waveX": .double(Double(layout.waveFrame.minX)),
            "waveW": .double(Double(layout.waveFrame.width)),
            "lo": .double(Double(layout.trim.lowerBound)),
            "hi": .double(Double(layout.trim.upperBound)),
            "outside": Self.color(colors.outside),
            "unplayed": Self.color(colors.unplayed),
            "played": Self.color(colors.played),
        ]))
        let motion = value != last ? ChatInputRecordingControlsLoom.motion(transition) : lastMotion
        CATransaction.begin()
        CATransaction.setDisableActions(!transition.isAnimated)
        if motion != lastMotion {
            lastMotion = motion
            _ = screen.handle("motion", [motion])
        }
        if value != last {
            last = value
            _ = screen.handle("update", [value])
        }
        CATransaction.commit()
        if Double(progress) != lastProgress {
            lastProgress = Double(progress)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            _ = screen.handle("progress", [.double(Double(progress))])
            CATransaction.commit()
        }
    }
}

final class ChatInputRecordingGlyphLoomHost {
    private final class Images: LoomImageSource {
        var state: CGImage?
        var lines: CGImage?

        func handles(_ name: String) -> Bool {
            name.hasPrefix("chatRecGlyph:")
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(name.hasPrefix("chatRecGlyph:lines:") ? lines : state, false)
            return nil
        }
    }

    struct Glyphs {
        var state: CGImage?
        var stateFrame: NSRect
        var lines: CGImage?
        var linesFrame: NSRect
        var send: CGFloat
        var linesOpacity: CGFloat
        var linesScale: CGFloat
    }

    let screen: ChatInputPartScreen
    let container = ChatInputSendLoomHost.Container()
    private let images = Images()
    private var last: Value = .null
    private var lastMotion: Value = .double(0)

    init?(context: any AccountContextProtocol, size: NSSize) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.recording.glyph", bundle: .module), environment: environment, account: nil, frame: frame, state: [:], libraries: nil, images: images) else { return nil }
        self.screen = screen
        container.addSubview(screen.view)
        container.frame = frame
    }

    private static func name(_ kind: String, _ image: CGImage?) -> Value {
        .string(image.map { "chatRecGlyph:\(kind):\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? "")
    }

    func update(_ glyphs: Glyphs, size: NSSize, transition: ContainedViewLayoutTransition) {
        let frame = NSRect(origin: .zero, size: size)
        if container.frame != frame {
            container.frame = frame
            screen.view.frame = frame
        }
        images.state = glyphs.state
        images.lines = glyphs.lines
        let value: Value = .record(LoomRecord([
            "state": Self.name("state", glyphs.state),
            "stateX": .double(Double(glyphs.stateFrame.minX)),
            "stateY": .double(Double(glyphs.stateFrame.minY)),
            "stateW": .double(Double(glyphs.stateFrame.width)),
            "stateH": .double(Double(glyphs.stateFrame.height)),
            "lines": Self.name("lines", glyphs.lines),
            "linesX": .double(Double(glyphs.linesFrame.minX)),
            "linesY": .double(Double(glyphs.linesFrame.minY)),
            "linesW": .double(Double(glyphs.linesFrame.width)),
            "linesH": .double(Double(glyphs.linesFrame.height)),
            "send": .double(Double(glyphs.send)),
            "linesOpacity": .double(Double(glyphs.linesOpacity)),
            "linesScale": .double(Double(glyphs.linesScale)),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ]))
        guard value != last else { return }
        last = value
        let motion = ChatInputRecordingControlsLoom.motion(transition)
        CATransaction.begin()
        CATransaction.setDisableActions(!transition.isAnimated)
        if motion != lastMotion {
            lastMotion = motion
            _ = screen.handle("motion", [motion])
        }
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }
}
