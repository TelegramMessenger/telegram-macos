import Foundation
import LoomCore
import PlatformServices

public final class FormulaText: PlatformFormulaText {
    public static func install() { Platform.formulaText = FormulaText() }

    public func width(of text: String, size: CGFloat) -> CGFloat {
        LoomTextShapers.current.clusters(of: Self.line(text), style: LoomClusterStyle(font: .systemFont(ofSize: size))).reduce(0) { $0 + $1.advance }
    }

    public func mask(of text: String, size: CGFloat, scale: CGFloat, x: CGFloat) -> PlatformTextMask? {
        LoomTextShapers.current.mask(of: Self.line(text), font: .systemFont(ofSize: size), scale: scale, x: x).map {
            PlatformTextMask(x: $0.x, y: $0.y, width: $0.width, height: $0.height, bytes: $0.bytes)
        }
    }

    public func readsRightToLeft(_ text: String) -> Bool {
        LoomTextShapers.current.readingParts(of: Self.line(text)).contains { $0.level % 2 == 1 }
    }

    private static func line(_ text: String) -> String { String(text.map { $0.isNewline ? " " : $0 }) }
}
