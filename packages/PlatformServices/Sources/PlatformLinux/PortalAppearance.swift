import Foundation
import PlatformServices

public struct PortalRGB: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public struct PortalAppearanceSnapshot: Equatable, Sendable {
    public var colorScheme: Int?
    public var accentColor: PortalRGB?
    public var enableAnimations: Bool?

    public init(colorScheme: Int? = nil, accentColor: PortalRGB? = nil, enableAnimations: Bool? = nil) {
        self.colorScheme = colorScheme
        self.accentColor = accentColor
        self.enableAnimations = enableAnimations
    }
}

public enum PortalAppearanceSignal: Equatable, Sendable {
    case changed
    case invalidated
}

public protocol PortalAppearanceBus: AnyObject {
    func read(_ reply: @escaping (PortalAppearanceSnapshot?) -> Void)
    func observe(_ handler: @escaping (PortalAppearanceSignal) -> Void) -> PlatformObservation
}

public final class PortalAppearance: DesktopAppearance<PortalRGB> {
    private let bus: PortalAppearanceBus
    private let themeFiles: LinuxThemeFiles?
    private let portalLock = NSLock()
    private var observation: PlatformObservation?
    private var themeFilesObservation: PlatformObservation?
    private var generation = 0
    private var portal: PortalAppearanceSnapshot?

    public convenience init(bus: PortalAppearanceBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.init(bus: bus, themeFiles: LinuxThemeFiles(ProcessInfo.processInfo.environment, home: NSHomeDirectory()), deliver: deliver)
    }

    init(bus: PortalAppearanceBus, themeFiles: LinuxThemeFiles?,
         timer: @escaping PushOrPoll.Timer = PushOrPoll.live,
         watch: ((@escaping () -> Void) -> PlatformObservation?)? = nil,
         deliver: @escaping (@escaping () -> Void) -> Void) {
        self.bus = bus
        self.themeFiles = themeFiles
        super.init(initialState: DesktopAppearanceState(effectiveAppearance: .unknown), deliver: deliver)
        observation = bus.observe { [weak self] _ in self?.refresh() }
        if let themeFiles {
            let files = themeFiles.watchedFiles
            themeFilesObservation = PushOrPoll(silentEvery: 10, timer: timer, source: watch ?? { LinuxFileWatch(files, changed: $0) }) { [weak self] in self?.update() }
        }
        refresh()
    }

    deinit {
        observation?.cancel()
        themeFilesObservation?.cancel()
    }

    public var accentColorValue: PortalRGB? { accent }

    public var platformAccentColor: PlatformDeviceRGBA? {
        guard let color = accentColorValue else { return nil }
        return (red: CGFloat(color.red), green: CGFloat(color.green), blue: CGFloat(color.blue), alpha: 1)
    }

    private func refresh() {
        let current: Int = portalLock.withLock { generation += 1; return generation }
        bus.read { [weak self] snapshot in self?.apply(snapshot, generation: current) }
    }

    private func apply(_ snapshot: PortalAppearanceSnapshot?, generation current: Int) {
        let isCurrent: Bool = portalLock.withLock {
            guard generation == current else { return false }
            portal = snapshot
            return true
        }
        if isCurrent { update() }
    }

    private func update() {
        let files = themeFiles?.read()
        let notify: (() -> Void)? = portalLock.withLock {
            let colorScheme = portal?.colorScheme.flatMap { (1...2).contains($0) ? $0 : nil } ?? files?.colorScheme
            let accentColor = portal?.accentColor.flatMap { [$0.red, $0.green, $0.blue].allSatisfy((0...1).contains) ? $0 : nil } ?? files?.accentColor
            let animationsEnabled = portal?.enableAnimations != false && files?.enableAnimations != false
            return commit(DesktopAppearanceState(effectiveAppearance: colorScheme == 1 ? .dark : .light, accent: accentColor, reduceMotion: !animationsEnabled))
        }
        notify?()
    }
}

extension PortalAppearance: PlatformAccentSource {}
