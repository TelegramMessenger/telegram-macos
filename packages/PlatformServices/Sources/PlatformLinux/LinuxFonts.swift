#if !os(Windows)
import Foundation
import PlatformServices

public final class LinuxFonts: InstalledFonts {
    private static let emojiFamilies = ["Noto Color Emoji", "Apple Color Emoji", "Twemoji", "JoyPixels", "OpenMojiColor"]
    private static let textFamilies = ["Noto Sans", "DejaVu Sans", "Liberation Sans", "Nimbus Sans", "Cantarell", "Adwaita Sans", "Ubuntu"]
    private static let monospacedFamilies = ["Noto Sans Mono", "DejaVu Sans Mono", "Liberation Mono", "Ubuntu Mono"]

    public init(environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) {
        let user = environment["XDG_DATA_HOME"] ?? "", system = environment["XDG_DATA_DIRS"] ?? ""
        let shared = (system.isEmpty ? "/usr/local/share:/usr/share" : system).components(separatedBy: ":")
        let directories = [(user.hasPrefix("/") ? user : home + "/.local/share") + "/fonts", home + "/.fonts"] + shared.filter { $0.hasPrefix("/") }.map { $0 + "/fonts" }
        super.init(directories: directories, emoji: Self.emojiFamilies, text: Self.textFamilies, printed: Self.textFamilies, monospaced: Self.monospacedFamilies)
    }
}
#endif
