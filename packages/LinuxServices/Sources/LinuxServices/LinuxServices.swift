import Foundation
import IsolatedProcess
import PlatformLinux
import PlatformServices
#if os(Linux)

public enum LinuxServices {
    public struct Options {
        public var sharing: DesktopShareTransport?
        public var shareSurface: () -> PlatformShareSurface?
        public var hyprland: ((String) -> String)?
        public var network: PlatformNetwork?
        public var passkeys: PlatformPasskeys?
        public var captureDevices: PlatformCaptureDevices?
        public var input: PlatformInput?
        public var codeSigning: PlatformCodeSigning?
        public var callSound: PlatformCallSound?
        public var textScale: ((Double) -> Void)?
        public var timeZone: LinuxTimeZoneBus?
        public var screenCast: PortalScreenCastBus?
        public var followsTimeZone: Bool
        public var films: PlatformFilms?
        public var systemProxy: PlatformSystemProxy?

        public init(sharing: DesktopShareTransport? = nil, shareSurface: @escaping () -> PlatformShareSurface? = { nil }, hyprland: ((String) -> String)? = nil, network: PlatformNetwork? = nil, passkeys: PlatformPasskeys? = nil, captureDevices: PlatformCaptureDevices? = nil, input: PlatformInput? = nil, codeSigning: PlatformCodeSigning? = nil, callSound: PlatformCallSound? = nil,
                    timeZone: LinuxTimeZoneBus? = nil, screenCast: PortalScreenCastBus? = nil, followsTimeZone: Bool = true, films: PlatformFilms? = nil, systemProxy: PlatformSystemProxy? = nil,
                    textScale: ((Double) -> Void)? = nil) {
            (self.sharing, self.shareSurface, self.hyprland) = (sharing, shareSurface, hyprland)
            self.textScale = textScale
            (self.network, self.passkeys, self.captureDevices, self.input, self.codeSigning, self.callSound) = (network, passkeys, captureDevices, input, codeSigning, callSound)
            (self.timeZone, self.screenCast, self.followsTimeZone, self.films, self.systemProxy) = (timeZone, screenCast, followsTimeZone, films, systemProxy)
        }
    }

    private static var installed: PlatformServicing?
    private static let clockQueue = DispatchQueue(label: "org.telegram.LinuxClockFormat")
    private static let scaleQueue = DispatchQueue(label: "org.telegram.LinuxTextScale")
    private static var clock: LinuxClockFormat?
    private static var textScale: LinuxTextScale?

    public static func base(isolatedHelpers: IsolatedBackend, options: Options = Options()) -> PlatformServicing {
        Platform.headless(
            isolatedHelpers: isolatedHelpers,
            input: options.input,
            network: options.network ?? PortableNetwork(),
            passkeys: options.passkeys,
            captureDevices: options.captureDevices ?? HeadlessCaptureDevices(),
            fonts: LinuxFonts(),
            sharing: options.sharing.map { DesktopSharing(transport: $0) },
            captureProtection: options.hyprland.map { LinuxCaptureProtection(hyprlandRequest: $0) }, callSound: options.callSound, codeSigning: options.codeSigning,
            screenSharing: screenSharing(options), films: options.films, systemProxy: options.systemProxy)
    }

    private static func screenSharing(_ options: Options) -> PlatformScreenSharing? {
        if let server = LinuxX11ShareServer() { return LinuxX11ScreenSharing(system: server, makeSurface: options.shareSurface) }
        guard LinuxWaylandScreenSharing.isWaylandSession(), let bus = options.screenCast else { return nil }
        return LinuxWaylandScreenSharing(bus: bus)
    }

    private static let followed = NSLock()
    private static var zone: LinuxTimeZone?

    private static func follow(_ options: Options) {
        let started = options.followsTimeZone ? LinuxTimeZone.system(bus: options.timeZone) : nil
        let previous = followed.withLock { () -> LinuxTimeZone? in
            defer { zone = started }
            return zone
        }
        previous?.stop()
    }

    public static func services(_ options: Options = Options()) -> (IsolatedBackend) -> PlatformServicing {
        { follow(options); return base(isolatedHelpers: $0, options: options) }
    }

    @discardableResult
    public static func install(directory: URL? = nil, options: Options = Options()) -> Bool {
        guard Platform.isHeadless, Platform.current !== installed else { return false }
        ProcessIsolatedBackend.install(directory: directory, services: services(options))
        Platform.installSystemProxy(options.systemProxy ?? LinuxSystemProxy(bus: nil))
        Platform.installCodeSigning(options.codeSigning)
        installed = Platform.current
        let environment = ProcessInfo.processInfo.environment, home = NSHomeDirectory()
        clockQueue.async { clock = LinuxClockFormat(environment, home: home) }
        scaleQueue.async { [scale = options.textScale] in
            textScale = scale.flatMap { LinuxTextScale(environment, home: home, changed: $0) }
        }
        return true
    }
}
#endif
