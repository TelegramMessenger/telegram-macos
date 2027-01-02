import Foundation
import PlatformServices
#if os(Windows)
import IsolatedProcess
import PlatformWindows
#endif

public enum WindowsServices {
    #if os(Windows)
    public struct Options {
        public var input: PlatformInput?
        public var films: PortableFilms?
        public var audio: PlatformAudio?
        public var codeSigning: PlatformCodeSigning?

        public init(input: PlatformInput? = nil, films: PortableFilms? = nil, audio: PlatformAudio? = nil, codeSigning: PlatformCodeSigning? = nil) {
            (self.input, self.films, self.audio, self.codeSigning) = (input, films, audio, codeSigning)
        }
    }

    private static var installed: PlatformServicing?

    public static func base(isolatedHelpers: IsolatedBackend, options: Options = Options()) -> PlatformServicing {
        Platform.headless(isolatedHelpers: isolatedHelpers, input: options.input, fonts: WindowsFonts(), audio: options.audio, codeSigning: options.codeSigning, films: options.films)
    }

    @discardableResult
    public static func install(directory: URL? = nil, options: Options = Options()) -> Bool {
        guard Platform.isHeadless, Platform.current !== installed else { return false }
        WindowsStartImages.prefetch()
        ProcessIsolatedBackend.install(directory: directory) { base(isolatedHelpers: $0, options: options) }
        Platform.installAudio(options.audio ?? WindowsAudio())
        Platform.installCodeSigning(options.codeSigning ?? WindowsCodeSigning())
        installed = Platform.current
        return true
    }
    #endif
}
