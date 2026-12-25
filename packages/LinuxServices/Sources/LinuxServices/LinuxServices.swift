import Foundation
import IsolatedProcess
import PlatformLinux
import PlatformServices
#if os(Linux)

public enum LinuxServices {
    public struct Options {
        public var geocoder: URL?
        public var transport: LinuxGeocoder.Transport
        public var glass: (host: LinuxGlassHost, capability: LinuxGlassMode)?
        public var sharing: DesktopShareTransport?
        public var hyprland: ((String) -> String)?
        public var network: PlatformNetwork?
        public var passkeys: PlatformPasskeys?
        public var captureDevices: PlatformCaptureDevices?
        public var input: PlatformInput?
        public var codeSigning: PlatformCodeSigning?
        public var callSound: PlatformCallSound?

        public init(geocoder: URL? = nil, transport: @escaping LinuxGeocoder.Transport = LinuxGeocoder.http,
                    glass: (host: LinuxGlassHost, capability: LinuxGlassMode)? = nil, sharing: DesktopShareTransport? = nil,
                    hyprland: ((String) -> String)? = nil, network: PlatformNetwork? = nil, passkeys: PlatformPasskeys? = nil, captureDevices: PlatformCaptureDevices? = nil, input: PlatformInput? = nil, codeSigning: PlatformCodeSigning? = nil, callSound: PlatformCallSound? = nil) {
            (self.geocoder, self.transport, self.glass, self.sharing, self.hyprland) = (geocoder, transport, glass, sharing, hyprland)
            (self.network, self.passkeys, self.captureDevices, self.input, self.codeSigning, self.callSound) = (network, passkeys, captureDevices, input, codeSigning, callSound)
        }
    }

    private static var installed: PlatformServicing?

    public static func base(isolatedHelpers: IsolatedBackend, options: Options = Options()) -> PlatformServicing {
        Platform.headless(
            isolatedHelpers: isolatedHelpers,
            input: options.input,
            network: options.network,
            passkeys: options.passkeys,
            captureDevices: options.captureDevices ?? HeadlessCaptureDevices(),
            fonts: LinuxFonts(),
            geocoder: options.geocoder.map { LinuxGeocoder(endpoint: $0, transport: options.transport) },
            sharing: options.sharing.map { DesktopSharing(transport: $0) },
            glass: options.glass.map { LinuxGlassFactory(host: $0.host, capability: $0.capability) },
            captureProtection: options.hyprland.map { LinuxCaptureProtection(hyprlandRequest: $0) }, callSound: options.callSound, codeSigning: options.codeSigning,
            screenSharing: LinuxX11ShareServer().map { LinuxX11ScreenSharing(system: $0) })
    }

    public static func services(_ options: Options = Options()) -> (IsolatedBackend) -> PlatformServicing { { base(isolatedHelpers: $0, options: options) } }

    @discardableResult
    public static func install(directory: URL? = nil, options: Options = Options()) -> Bool {
        guard Platform.isHeadless, Platform.current !== installed else { return false }
        ProcessIsolatedBackend.install(directory: directory, services: services(options))
        installed = Platform.current
        return true
    }
}
#endif
