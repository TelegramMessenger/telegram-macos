import Foundation

public enum ImageDecodeIcns {
    private static let sizes: [String: Int] = ["icp4": 16, "icp5": 32, "icp6": 64, "ic07": 128, "ic08": 256, "ic09": 512, "ic10": 1024, "ic11": 32, "ic12": 64, "ic13": 256, "ic14": 512]

    public static func representation(in data: Data, pixels: Int) -> Data? {
        func word(_ at: Int) -> Int { Int(data[at]) << 24 | Int(data[at + 1]) << 16 | Int(data[at + 2]) << 8 | Int(data[at + 3]) }
        guard data.count >= 16, data.starts(with: "icns".utf8) else { return nil }
        var best: (size: Int, range: Range<Int>)?
        var offset = data.startIndex + 8
        while data.endIndex - offset >= 8 {
            let length = word(offset + 4)
            guard length >= 8, length <= data.endIndex - offset else { break }
            if length > 8, let size = sizes[String(decoding: data[offset ..< offset + 4], as: UTF8.self)],
               size >= pixels, best.map({ size < $0.size }) ?? true {
                best = (size, offset + 8 ..< offset + length)
            }
            offset += length
        }
        return best.map { data.subdata(in: $0.range) }
    }
}
