import Foundation
import PlatformServices
#if os(Windows)
import WinSDK
#endif

public typealias WindowsAssistiveState = DesktopAccessibilityState

public protocol WindowsAssistiveSource: DesktopAccessibilitySource {
    func currentAssistiveState() -> WindowsAssistiveState
}

public extension WindowsAssistiveSource {
    func currentState() -> DesktopAccessibilityState { currentAssistiveState() }
}

public final class WindowsAccessibility: DesktopAccessibility {
    private let appearance: WindowsAppearanceCenter
    private let caretBlinkTime: () -> UInt32

    public init(
        appearance: WindowsAppearanceCenter,
        assistive: WindowsAssistiveSource,
        caretBlinkTime: @escaping () -> UInt32 = WindowsAccessibility.systemCaretBlinkTime,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.appearance = appearance
        self.caretBlinkTime = caretBlinkTime
        super.init(source: assistive, deliver: deliver)
    }

    public override var reduceMotion: Bool { appearance.reduceMotion }
    public override var reduceTransparency: Bool { appearance.reduceTransparency }

    public override var caretBlinkInterval: TimeInterval? {
        switch caretBlinkTime() {
        case 0: return nil
        case .max: return 0
        case let milliseconds: return TimeInterval(milliseconds) / 1000
        }
    }

    public static func systemCaretBlinkTime() -> UInt32 {
        #if os(Windows)
        return GetCaretBlinkTime()
        #else
        return 0
        #endif
    }

    public override func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation {
        appearance.observeDisplayOptions(handler)
    }
}
