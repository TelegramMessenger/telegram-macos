import Foundation

public enum ImageDecodeStickerOutline {
    private static let alphabet = Array("AACAAAAHAAALMAAAQASTAVAAAZaacaaaahaaalmaaaqastava.az0123456789-,".utf8)

    public static func svg(_ data: Data, size: CGSize, side: Double) -> Data? {
        guard !data.isEmpty, data.count <= 16 * 1024 else { return nil }
        let unit = side / max(size.width, size.height), height = size.height * unit
        var svg = #"<svg width="\#(size.width * unit)" height="\#(height)"><g transform="translate(0 \#(height)) scale(1 -1)"><path d="M"#
        for byte in data {
            if byte >= 192 {
                svg.unicodeScalars.append(Unicode.Scalar(alphabet[Int(byte) - 192]))
            } else {
                if byte >= 64 { svg += byte < 128 ? "-" : "," }
                svg += String(byte & 63)
            }
        }
        return Data((svg + #"z"/></g></svg>"#).utf8)
    }
}
