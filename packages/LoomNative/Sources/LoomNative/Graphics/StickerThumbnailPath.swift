import Foundation

private let decodingMap = Array("AACAAAAHAAALMAAAQASTAVAAAZaacaaaahaaalmaaaqastava.az0123456789-,".utf8)

@_spi(Shimmer) public func decodeStickerThumbnailData(_ data: Data) -> String {
    guard data.count <= 16 << 10 else { return "Mz" }
    var path = [UInt8]()
    path.reserveCapacity(data.count * 3 + 2)
    path.append(77)
    for byte in data {
        if byte >= 192 {
            path.append(decodingMap[Int(byte) - 192])
        } else {
            if byte >= 128 { path.append(44) }
            else if byte >= 64 { path.append(45) }
            let value = byte & 63
            if value >= 10 { path.append(48 + value / 10) }
            path.append(48 + value % 10)
        }
    }
    path.append(122)
    return String(decoding: path, as: UTF8.self)
}
