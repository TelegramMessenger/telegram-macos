import CoreImage
import LoomAppKit
import TelegramTheme
import Colors

public enum QRCode {
    public static func matrix(_ payload: String, level: String = "M", scale: CGFloat) -> Value {
        guard !payload.isEmpty, let data = payload.data(using: .isoLatin1), let filter = CIFilter(name: "CIQRCodeGenerator") else { return .null }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue(level, forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage, let image = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(output, from: output.extent),
              let pixels = PlatformImage(image).pixels.map({ [UInt8]($0.premultipliedRGBA) }) else { return .null }
        let size = image.width
        let rows = (0 ..< size).map { y in Value.list((0 ..< size).map { .int(pixels[(y * size + $0) * 4] < 128 ? 1 : 0) }) }
        return .record(["size": .int(size), "rows": .list(rows), "scale": .double(Double(scale))])
    }

    public static func image(_ payload: String, ink: PlatformColor, paper: PlatformColor, emblem: CGImage?, side: CGFloat, radius: CGFloat = 0, scale: CGFloat = System.backingScale) -> CGImage? {
        let state: [String: Value] = ["code": matrix(payload, scale: scale), "side": .double(Double(side)), "radius": .double(Double(radius)),
                                      "ink": .string(ink.loomSRGBHex), "paper": .string(paper.loomSRGBHex), "shield": .bool(emblem == nil)]
        return state["code"] == .null ? nil : TelegramThemeInk.qrCode.renderIfPossible(state: state, theme: .light, images: emblem.map { ["emblem": $0] } ?? [:]) {
            $0.renderedImage(scale: scale, colorSpace: deviceColorSpace)
        }
    }
}
