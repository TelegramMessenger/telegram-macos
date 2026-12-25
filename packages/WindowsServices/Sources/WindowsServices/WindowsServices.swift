import Foundation
import IsolatedProcess
import PlatformServices
import PlatformWindows
#if os(Windows)

public enum WindowsServices {
    public struct Options {
        public var input: PlatformInput?
        public var films: PlatformFilms?

        public init(input: PlatformInput? = nil, films: PlatformFilms? = nil) { (self.input, self.films) = (input, films) }
    }

    private static var installed: PlatformServicing?

    public static func base(isolatedHelpers: IsolatedBackend, options: Options = Options()) -> PlatformServicing {
        Platform.headless(isolatedHelpers: isolatedHelpers, input: options.input, fonts: WindowsFonts(), films: options.films)
    }

    @discardableResult
    public static func install(directory: URL? = nil, options: Options = Options()) -> Bool {
        guard Platform.isHeadless, Platform.current !== installed else { return false }
        ProcessIsolatedBackend.install(directory: directory) { base(isolatedHelpers: $0, options: options) }
        installed = Platform.current
        return true
    }
}
#endif
