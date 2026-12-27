import Foundation
import IsolatedProcess
import PlatformServices
import PlatformWindows
#if os(Windows)

public enum WindowsServices {
    public struct Options {
        public var input: PlatformInput?
        public var films: PlatformFilms?
        public var audio: PlatformAudio?
        public var systemProxy: PlatformSystemProxy?
        public var codeSigning: PlatformCodeSigning?

        public init(input: PlatformInput? = nil, films: PlatformFilms? = nil, audio: PlatformAudio? = nil, systemProxy: PlatformSystemProxy? = nil, codeSigning: PlatformCodeSigning? = nil) {
            (self.input, self.films, self.audio, self.systemProxy, self.codeSigning) = (input, films, audio, systemProxy, codeSigning)
        }
    }

    private static var installed: PlatformServicing?

    public static func base(isolatedHelpers: IsolatedBackend, options: Options = Options()) -> PlatformServicing {
        Platform.headless(isolatedHelpers: isolatedHelpers, input: options.input, fonts: WindowsFonts(), audio: options.audio, codeSigning: options.codeSigning, films: options.films, systemProxy: options.systemProxy)
    }

    @discardableResult
    public static func install(directory: URL? = nil, options: Options = Options()) -> Bool {
        guard Platform.isHeadless, Platform.current !== installed else { return false }
        WindowsStartImages.prefetch()
        WindowsTimeZone.start()
        WindowsRegion.start()
        ProcessIsolatedBackend.install(directory: directory) { base(isolatedHelpers: $0, options: options) }
        Platform.installAudio(options.audio ?? WindowsAudio())
        Platform.installSystemProxy(options.systemProxy ?? WindowsSystemProxy.system)
        Platform.installCodeSigning(options.codeSigning ?? WindowsCodeSigning())
        installed = Platform.current
        return true
    }
}
#endif
