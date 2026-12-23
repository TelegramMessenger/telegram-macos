import Foundation

public enum PeerInfoPixelRows {
    public static func reversed(_ bytes: Data, rowBytes: Int) -> Data {
        guard rowBytes > 0, bytes.count % rowBytes == 0 else { return bytes }
        var result = Data(capacity: bytes.count)
        for row in (0 ..< bytes.count / rowBytes).reversed() {
            let start = bytes.startIndex + row * rowBytes
            result.append(bytes[start ..< start + rowBytes])
        }
        return result
    }
}
