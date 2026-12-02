import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCallsCore
import TelegramTheme
import Localization
import TelegramUtils
import ColorPalette


private let blue = NSColor(rgb: 0x0078ff)
private let lightBlue = NSColor(rgb: 0x59c7f8)
private let green = NSColor(rgb: 0x33c659)

private let purple =  NSColor(rgb: 0x766EE9)
private let lightPurple =  NSColor(rgb: 0xF05459)


public class CallStatusBarBackgroundView: View {
    private let wavesView: CallStatusBarWavesView
    public var audioLevel: Float = 0.0  {
        didSet {
            self.wavesView.updateAudioLevel(CGFloat(audioLevel))
        }
    }

    public var isFlat: Bool {
        get {
            return self.wavesView.isFlat
        }
        set {
            self.wavesView.isFlat = newValue
        }
    }

    public var speaking:(Bool, Bool, Bool)? = nil {
        didSet {
            if let speaking = self.speaking, (speaking.0 != oldValue?.0 || speaking.1 != oldValue?.1 || speaking.2 != oldValue?.2) {
                self.wavesView.updateColors(self.targetColors(theme: theme), animated: true)
            }
        }
    }

    private func targetColors(theme: TelegramPresentationTheme) -> (NSColor, NSColor) {
        if let speaking = self.speaking, speaking.1 {
            if speaking.2 {
                if speaking.0 {
                    return (green, blue)
                } else {
                    return (blue, lightBlue)
                }
            } else {
                return (purple, lightPurple)
            }
        } else {
            return (theme.colors.grayIcon, theme.colors.grayIcon.lighter())
        }
    }

    public override init() {
        self.wavesView = CallStatusBarWavesView()

        super.init()

        self.layer?.masksToBounds = false
        self.addSubview(self.wavesView)

        self.wavesView.isDarkAppearance = theme.colors.isDark
        self.wavesView.updateColors(self.targetColors(theme: theme), animated: false)

        NotificationCenter.default.addObserver(self, selector: #selector(applicationActivityChanged), name: NSApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applicationActivityChanged), name: NSApplication.didResignActiveNotification, object: nil)

        self.updateAnimations()

    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }


    public override func layout() {
        super.layout()

        let wavesFrame = NSMakeRect(0, 0, frame.width, frame.height + CallStatusBarWavesView.bottomOverflow)
        if self.wavesView.frame != wavesFrame {
            self.wavesView.frame = wavesFrame
            self.wavesView.update(barHeight: frame.height)
        }
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = (theme as! TelegramPresentationTheme)
        self.wavesView.isDarkAppearance = theme.colors.isDark
        self.wavesView.updateColors(self.targetColors(theme: theme), animated: true)
    }

    private let occlusionDisposable = MetaDisposable()
    private var isCurrentlyInHierarchy: Bool = false {
        didSet {
            updateAnimations()
        }
    }

    deinit {
        occlusionDisposable.dispose()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func applicationActivityChanged() {
        updateAnimations()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window = window as? Window {
            occlusionDisposable.set(window.takeOcclusionState.start(next: { [weak self] value in
                self?.isCurrentlyInHierarchy = value.contains(.visible)
            }))
        } else {
            occlusionDisposable.set(nil)
            isCurrentlyInHierarchy = false
        }
    }

    public func updateAnimations() {
        self.wavesView.isAnimating = isCurrentlyInHierarchy && NSApp.isActive
    }
}


func callNavigationStatusText(_ status: CallControllerStatusValue) -> String {
    switch status {
    case let .text(text, _): return text
    case let .startsIn(time):
        return L.chat.headerVoiceChatStartsIn(timerText(time - Int(Date().timeIntervalSince1970)))
    case let .timer(reference, _):
        let duration = Int32(CFAbsoluteTimeGetCurrent() - reference)
        if duration > 3600 {
            return String(format: "%02d:%02d:%02d", duration / 3600, duration / 60 % 60, duration % 60)
        }
        return String(format: "%02d:%02d", duration / 60 % 60, duration % 60)
    }
}
