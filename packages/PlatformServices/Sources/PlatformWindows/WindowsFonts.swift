import Foundation
import PlatformServices

public final class WindowsFonts: InstalledFonts {
    private static let fallbacks = ["Segoe UI Symbol", "Yu Gothic UI", "Malgun Gothic", "Microsoft JhengHei UI", "Microsoft YaHei UI", "Nirmala UI", "Leelawadee UI", "Ebrima", "Gadugi",
                                    "Segoe UI Historic", "Myanmar Text", "Microsoft Himalaya", "Mongolian Baiti", "Microsoft Yi Baiti", "Javanese Text", "Microsoft New Tai Lue",
                                    "Microsoft Tai Le", "Microsoft PhagsPa", "MV Boli", "Sans Serif Collection", "MingLiU-ExtB", "SimSun-ExtB", "SimSun-ExtG"]

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        super.init(directories: Self.directories(environment), emoji: ["Segoe UI Emoji"], text: ["Segoe UI", "Tahoma", "Arial"], fallbacks: Self.fallbacks,
                   printed: ["Segoe UI", "Arial", "Tahoma"], monospaced: ["Consolas", "Courier New"])
    }

    static func directories(_ environment: [String: String]) -> [String] {
        let values = Dictionary(environment.map { ($0.key.uppercased(), $0.value.replacingOccurrences(of: "\\", with: "/")) }) { first, _ in first }
        return [("LOCALAPPDATA", "/Microsoft/Windows/Fonts"), ("SYSTEMROOT", "/Fonts")].compactMap { name, folder in values[name].flatMap { $0.isEmpty ? nil : $0 + folder } }
    }
}
