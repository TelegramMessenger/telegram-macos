import Foundation

public enum ImageDecodeIcns {
    private static let sizes: [String: Int] = ["icp4": 16, "icp5": 32, "icp6": 64, "ic07": 128, "ic08": 256, "ic09": 512, "ic10": 1024, "ic11": 32, "ic12": 64, "ic13": 256, "ic14": 512]

    public static func readsElements(of data: Data, _ body: (_ type: String, _ payload: Range<Int>) -> Bool) -> Bool {
        guard data.count >= 8, data.starts(with: "icns".utf8) else { return false }
        var offset = data.startIndex + 8
        while data.endIndex - offset >= 8 {
            let length = data[offset + 4 ..< offset + 8].reduce(0) { $0 << 8 | Int($1) }
            guard length >= 8, length <= data.endIndex - offset,
                  body(String(decoding: data[offset ..< offset + 4], as: UTF8.self), offset + 8 ..< offset + length) else { return false }
            offset += length
        }
        return offset == data.endIndex
    }

    public static func representation(in data: Data, pixels: Int) -> Data? {
        var best: (size: Int, range: Range<Int>)?
        _ = readsElements(of: data) { type, payload in
            if !payload.isEmpty, let size = sizes[type], size >= pixels, best.map({ size < $0.size }) ?? true { best = (size, payload) }
            return true
        }
        return best.map { data.subdata(in: $0.range) }
    }
}
