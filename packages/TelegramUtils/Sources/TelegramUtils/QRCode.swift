import Foundation
import FoundationUtils
import LoomCore
import LoomUI
import PlatformServices
import TelegramTheme
import Colors

public enum QRCode {
    public static func matrix(_ payload: String, level: String = "M", scale: CGFloat) -> Value {
        guard let correction = QRCodeEncoder.Correction(rawValue: level), let code = QRCodeEncoder(payload, correction: correction) else { return .null }
        let modules = -1 ... code.size
        let rows = modules.map { y in Value.list(modules.map { .int(code[$0, y] ? 1 : 0) }) }
        return .record(["size": .int(modules.count), "rows": .list(rows), "scale": .double(Double(scale))])
    }

    public static func image(_ payload: String, ink: PlatformColor, paper: PlatformColor, emblem: LoomPixelImage?, side: CGFloat, radius: CGFloat = 0, scale: CGFloat = System.backingScale) -> LoomPixelImage? {
        let state: [String: Value] = ["code": matrix(payload, scale: scale), "side": .double(Double(side)), "radius": .double(Double(radius)),
                                      "ink": .string(ink.loomSRGBHex), "paper": .string(paper.loomSRGBHex), "shield": .bool(emblem == nil)]
        return state["code"] == .null ? nil : TelegramThemeInk.qrCode.renderIfPossible(state: state, theme: .light, images: emblem.map { ["emblem": $0] } ?? [:]) {
            $0.renderedImage(scale: scale, colorSpace: deviceColorSpace)
        }
    }
}
