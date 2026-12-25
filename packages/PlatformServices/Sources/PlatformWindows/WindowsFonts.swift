import Foundation
import PlatformServices

public final class WindowsFonts: PlatformFonts {
    private static let fallbacks = ["Segoe UI Symbol", "Yu Gothic UI", "Malgun Gothic", "Microsoft JhengHei UI", "Microsoft YaHei UI", "Nirmala UI", "Leelawadee UI", "Ebrima", "Gadugi",
                                    "Segoe UI Historic", "Myanmar Text", "Microsoft Himalaya", "Mongolian Baiti", "Microsoft Yi Baiti", "Javanese Text", "Microsoft New Tai Lue",
                                    "Microsoft Tai Le", "Microsoft PhagsPa", "MV Boli", "Sans Serif Collection", "MingLiU-ExtB", "SimSun-ExtB", "SimSun-ExtG"]
    private let fonts: InstalledFonts

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        fonts = InstalledFonts(directories: Self.directories(environment), emoji: ["Segoe UI Emoji"], text: ["Segoe UI", "Tahoma", "Arial"], fallbacks: Self.fallbacks)
    }

    static func directories(_ environment: [String: String]) -> [String] {
        let values = Dictionary(environment.map { ($0.key.uppercased(), $0.value.replacingOccurrences(of: "\\", with: "/")) }) { first, _ in first }
        return [("LOCALAPPDATA", "/Microsoft/Windows/Fonts"), ("SYSTEMROOT", "/Fonts")].compactMap { name, folder in values[name].flatMap { $0.isEmpty ? nil : $0 + folder } }
    }

    public func typeface(named name: String?, size: CGFloat) -> PlatformTypeface { fonts.typeface(named: name, size: size) }
}
