import Foundation
import PlatformServices

public struct LinuxAccessibilityState: DesktopAssistiveState {
    public var reduceMotion: Bool
    public var reduceTransparency: Bool
    public var screenReaderEnabled: Bool
    public var switchControlEnabled: Bool

    public init(
        reduceMotion: Bool = false,
        reduceTransparency: Bool = false,
        screenReaderEnabled: Bool = false,
        switchControlEnabled: Bool = false
    ) {
        self.reduceMotion = reduceMotion
        self.reduceTransparency = reduceTransparency
        self.screenReaderEnabled = screenReaderEnabled
        self.switchControlEnabled = switchControlEnabled
    }

    public init() { self.init(reduceMotion: false) }

    public func displayOptionsDiffer(from other: LinuxAccessibilityState) -> Bool {
        reduceMotion != other.reduceMotion || reduceTransparency != other.reduceTransparency
    }
}

public protocol LinuxAccessibilitySource: AnyObject {
    func currentState() -> LinuxAccessibilityState
    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation
    func announce(_ text: String)
}

public final class LinuxAccessibility: DesktopAccessibility<LinuxAccessibilityState>, PlatformAccessibility {
    public init(
        source: LinuxAccessibilitySource,
        maxAnnouncementUTF16Units: Int = defaultMaxAnnouncementUTF16Units,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        super.init(read: source.currentState, observeChanges: source.observeChanges, speak: source.announce,
                   maxAnnouncementUTF16Units: maxAnnouncementUTF16Units, deliver: deliver)
    }

    public var reduceMotion: Bool { state.reduceMotion }
    public var reduceTransparency: Bool { state.reduceTransparency }
}
