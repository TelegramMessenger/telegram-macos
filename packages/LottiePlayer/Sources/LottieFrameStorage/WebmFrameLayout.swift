import Foundation

package struct WebmFrameLayout {
    private let width: Int
    private let height: Int
    private let bytesPerRow: Int
    package var byteCount: Int { height * bytesPerRow }

    package init?(size: CGSize, backingScale: Int, bytesPerRow: (Int, Int) -> Int?) {
        guard backingScale > 0,
              let w = Int(exactly: size.width.rounded(.towardZero)), w > 0,
              let h = Int(exactly: size.height.rounded(.towardZero)), h > 0,
              max(w, h) <= Int.max / backingScale else { return nil }
        width = w * backingScale
        height = h * backingScale
        guard let stride = bytesPerRow(width, height), stride / 4 >= width, stride <= Int.max / height else { return nil }
        self.bytesPerRow = stride
    }

    package func pixels(_ convert: (Int, Int, Int) -> Data?) -> [UInt8]? {
        guard let data = convert(width, height, bytesPerRow), data.count == byteCount else { return nil }
        return [UInt8](data)
    }
}
