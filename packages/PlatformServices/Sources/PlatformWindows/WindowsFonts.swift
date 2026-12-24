import Foundation
import PlatformServices

public final class WindowsFonts: PlatformFonts {
    private let installedFiles: PlatformInstalledFonts

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        func folder(_ name: String) -> String? { environment.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value }
        let system = folder("SystemRoot").map { $0 + "/Fonts" }
        let own = folder("LOCALAPPDATA").map { $0 + "/Microsoft/Windows/Fonts" }
        installedFiles = PlatformInstalledFonts(directories: [own, system].compactMap { $0 }, families: ["Segoe UI", "Arial", "Tahoma"],
                                                monospacedFamilies: ["Consolas", "Courier New"])
    }

    public func typeface(named name: String?, size: CGFloat) -> PlatformTypeface {
        Platform.headless().fonts.typeface(named: name, size: size)
    }

    public func fontFile(for font: PlatformPDFFont) -> PlatformFontFile? { installedFiles.file(for: font) }

    public func fontFile(containing scalar: Unicode.Scalar, for font: PlatformPDFFont) -> PlatformFontFile? {
        installedFiles.file(containing: scalar, for: font)
    }
}
