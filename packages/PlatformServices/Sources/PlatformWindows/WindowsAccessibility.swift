import Foundation
import PlatformServices

public struct WindowsAssistiveState: DesktopAssistiveState {
    public var screenReaderEnabled: Bool
    public var switchControlEnabled: Bool

    public init(screenReaderEnabled: Bool = false, switchControlEnabled: Bool = false) {
        self.screenReaderEnabled = screenReaderEnabled
        self.switchControlEnabled = switchControlEnabled
    }

    public init() { self.init(screenReaderEnabled: false) }
    public func displayOptionsDiffer(from other: WindowsAssistiveState) -> Bool { false }
}

public protocol WindowsAssistiveSource: AnyObject {
    func currentAssistiveState() -> WindowsAssistiveState
    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation
    func announce(_ text: String)
}

public final class WindowsAccessibility: DesktopAccessibility<WindowsAssistiveState>, PlatformAccessibility {
    private let appearance: WindowsAppearanceCenter

    public init(
        appearance: WindowsAppearanceCenter,
        assistive: WindowsAssistiveSource,
        maxAnnouncementUTF16Units: Int = defaultMaxAnnouncementUTF16Units,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.appearance = appearance
        super.init(read: assistive.currentAssistiveState, observeChanges: assistive.observeChanges, speak: assistive.announce,
                   maxAnnouncementUTF16Units: maxAnnouncementUTF16Units, deliver: deliver)
    }

    public var reduceMotion: Bool { appearance.reduceMotion }
    public var reduceTransparency: Bool { appearance.reduceTransparency }
    public override func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation { appearance.observeDisplayOptions(handler) }
}
