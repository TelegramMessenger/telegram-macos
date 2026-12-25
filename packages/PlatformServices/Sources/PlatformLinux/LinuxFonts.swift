#if !os(Windows)
import Foundation
import PlatformServices

public final class LinuxFonts: PlatformFonts {
    private static let emojiFamilies = ["Noto Color Emoji", "Apple Color Emoji", "Twemoji", "JoyPixels", "OpenMojiColor"]
    private static let textFamilies = ["Noto Sans", "DejaVu Sans", "Liberation Sans", "Nimbus Sans", "Cantarell", "Adwaita Sans", "Ubuntu"]
    private let fonts: InstalledFonts

    public init(environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) {
        let user = environment["XDG_DATA_HOME"] ?? "", system = environment["XDG_DATA_DIRS"] ?? ""
        let shared = (system.isEmpty ? "/usr/local/share:/usr/share" : system).components(separatedBy: ":")
        let directories = [(user.hasPrefix("/") ? user : home + "/.local/share") + "/fonts", home + "/.fonts"] + shared.filter { $0.hasPrefix("/") }.map { $0 + "/fonts" }
        fonts = InstalledFonts(directories: directories, emoji: Self.emojiFamilies, text: Self.textFamilies)
    }

    public func typeface(named name: String?, size: CGFloat) -> PlatformTypeface { fonts.typeface(named: name, size: size) }
}
#endif
