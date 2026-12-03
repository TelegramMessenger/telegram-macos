import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI
import TelegramMedia

final class ChatInputRecordingLoomHost {
    let screen: ChatInputPartScreen
    private var last: Value = .null
    private var lastTimer = ""
    private var fade = 0

    var view: NSView { screen.view }

    init?(context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.recording", bundle: .module), environment: environment, account: nil, frame: .zero, state: [:], libraries: nil, images: nil) else { return nil }
        self.screen = screen
    }

    private var measuredTimer: (font: NSFont, height: CGFloat)?
    private var blinks = 1

    func timerHeight(_ font: NSFont) -> CGFloat {
        if let measuredTimer, measuredTimer.font == font {
            return measuredTimer.height
        }
        let layout = TextViewLayout(.initialize(string: "0:00,00", color: .black, font: font), maximumNumberOfLines: 1, alignment: .left)
        layout.measure(width: .greatestFiniteMagnitude)
        measuredTimer = (font, layout.layoutSize.height)
        return layout.layoutSize.height
    }

    func blink(_ on: Bool) {
        let value = on ? abs(blinks) + 1 : -abs(blinks)
        guard value != blinks else { return }
        blinks = value
        _ = screen.handle("blink", [.int(value)])
    }

    func timer(_ text: String) {
        guard text != lastTimer else { return }
        lastTimer = text
        _ = screen.handle("timer", [.string(text)])
    }

    func update(width: CGFloat, theme: TelegramPresentationTheme, timerX: CGFloat, timerY: CGFloat, descText: String, descX: CGFloat, descY: CGFloat, descWidth: CGFloat, fadeIn: Bool) {
        if fadeIn {
            fade += 1
        }
        let value: Value = .record(LoomRecord([
            "w": .double(Double(width)),
            "dot": .string(ChatInputAccessoryLoomContent.color(theme.colors.accent)),
            "fg": .string(ChatInputAccessoryLoomContent.color(theme.colors.text)),
            "timerX": .double(Double(timerX)),
            "timerY": .double(Double(timerY)),
            "desc": .string(descText),
            "descX": .double(Double(descX)),
            "descY": .double(Double(descY)),
            "descW": .double(Double(descWidth)),
            "fadeFrom": .double(fade > 0 ? 0 : 1),
            "fade": .int(fade),
        ]))
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }
}

final class ChatInputTrimPillLoomHost {
    let screen: ChatInputPartScreen
    let container = ChatInputSendLoomHost.Container()
    private let images = ChatLoomSingleImage(prefix: "chatTrim:")
    private var last: Value = .null

    var accessibilityDuration: String? {
        screen.value(of: "accessibilityDuration")?.asString
    }

    init?(context: any AccountContextProtocol, icon: CGImage?, size: NSSize) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        images.image = icon
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.trimpill", bundle: .module), environment: environment, account: nil, frame: frame, state: [:], libraries: nil, images: images) else { return nil }
        self.screen = screen
        container.addSubview(screen.view)
        container.frame = frame
    }

    func update(icon: CGImage?, iconFrame: NSRect, text: String, textFrame: NSRect, showText: Bool, color: NSColor, size: NSSize) {
        container.frame = NSRect(origin: .zero, size: size)
        screen.view.frame = container.bounds
        images.image = icon
        let value: Value = .record(LoomRecord([
            "icon": .string(images.identityKey(for: icon)),
            "iconX": .double(Double(iconFrame.minX)),
            "iconY": .double(Double(iconFrame.minY)),
            "iconW": .double(Double(iconFrame.width)),
            "iconH": .double(Double(iconFrame.height)),
            "text": .string(text),
            "textX": .double(Double(textFrame.minX)),
            "textY": .double(Double(textFrame.minY)),
            "showText": .bool(showText),
            "color": .string(ChatInputAccessoryLoomContent.color(color)),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ]))
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }
}

final class ChatInputTrimWaveLoomHost {
    let screen: ChatInputPartScreen
    let container = ChatInputSendLoomHost.Container()
    private var last: Value = .null
    private var lastProgress: Double
    private var peaksCache = ChatInputWaveformPeaksCache()

    init?(context: any AccountContextProtocol, frame: NSRect) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let bounds = NSRect(origin: .zero, size: frame.size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.trimwave", bundle: .module), environment: environment, account: nil, frame: bounds, state: [:], libraries: nil, images: nil) else { return nil }
        self.screen = screen
        lastProgress = screen.value(of: "progress")?.asDouble ?? .nan
        container.addSubview(screen.view)
        container.frame = frame
    }

    func update(frame: NSRect, waveform: AudioWaveform?, trim: Range<CGFloat>, progress: CGFloat, outside: NSColor, unplayed: NSColor, played: NSColor) {
        if container.frame != frame {
            container.frame = frame
            screen.view.frame = container.bounds
        }
        container.isHidden = waveform == nil
        let value: Value = .record(LoomRecord([
            "peaks": peaksCache.peaks(for: waveform, width: frame.width),
            "width": .double(Double(frame.width)),
            "height": .double(Double(frame.height)),
            "lo": .double(Double(trim.lowerBound)),
            "hi": .double(Double(trim.upperBound)),
            "outside": .string(ChatInputAccessoryLoomContent.color(outside)),
            "unplayed": .string(ChatInputAccessoryLoomContent.color(unplayed)),
            "played": .string(ChatInputAccessoryLoomContent.color(played)),
        ]))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if value != last {
            last = value
            _ = screen.handle("update", [value])
        }
        if Double(progress) != lastProgress {
            lastProgress = Double(progress)
            _ = screen.handle("progress", [.double(Double(progress))])
        }
        CATransaction.commit()
    }
}
