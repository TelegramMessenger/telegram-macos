import DocumentMessages
import Foundation
import DocumentRecords

extension DocumentClient {
    @discardableResult
    public func wallpaperSVG(data: Data, size: CGSize, pattern: DocumentImagePreview? = nil, render: Bool = true, scale: CGFloat = 1, completion: @escaping (DocumentWallpaperResult?) -> Void) -> DocumentCancellation {
        let input = DocumentWallpaperInput(data: data, size: size, pattern: pattern, render: render, scale: scale)
        guard let bytes = DocumentWallpaperWire.encode(input) else { return deliver(nil, to: completion) }
        return parseNative(data: bytes, kind: .wallpaper, decode: DocumentWallpaperWire.decodeResult, completion: completion)
    }
}
