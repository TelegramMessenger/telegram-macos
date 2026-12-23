import Foundation
import PlatformServices

public struct WindowsAssistiveState: Equatable {
    public var screenReaderEnabled: Bool
    public var switchControlEnabled: Bool

    public init(screenReaderEnabled: Bool = false, switchControlEnabled: Bool = false) {
        self.screenReaderEnabled = screenReaderEnabled
        self.switchControlEnabled = switchControlEnabled
    }
}

public protocol WindowsAssistiveSource: AnyObject {
    func currentAssistiveState() -> WindowsAssistiveState
    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation
    func announce(_ text: String)
}

public final class WindowsAccessibility: DesktopAccessibility {
    private final class Source: DesktopAccessibilitySource {
        private let assistive: WindowsAssistiveSource

        init(_ assistive: WindowsAssistiveSource) { self.assistive = assistive }

        func currentState() -> DesktopAccessibilityState {
            let state = assistive.currentAssistiveState()
            return DesktopAccessibilityState(screenReaderEnabled: state.screenReaderEnabled, switchControlEnabled: state.switchControlEnabled)
        }

        func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation { assistive.observeChanges(handler) }
        func announce(_ text: String) { assistive.announce(text) }
    }

    private let appearance: WindowsAppearanceCenter

    public init(
        appearance: WindowsAppearanceCenter,
        assistive: WindowsAssistiveSource,
        maxAnnouncementUTF16Units: Int = defaultMaxAnnouncementUTF16Units,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.appearance = appearance
        super.init(source: Source(assistive), maxAnnouncementUTF16Units: maxAnnouncementUTF16Units, deliver: deliver)
    }

    public override var reduceMotion: Bool { appearance.reduceMotion }
    public override var reduceTransparency: Bool { appearance.reduceTransparency }

    public override func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation {
        appearance.observeDisplayOptions(handler)
    }
}
