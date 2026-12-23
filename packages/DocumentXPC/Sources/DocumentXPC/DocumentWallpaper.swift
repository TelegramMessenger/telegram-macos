import Foundation
import DocumentRecords

extension DocumentClient {
    @discardableResult
    public func wallpaperSVG(data: Data, size: CGSize, pattern: DocumentImagePreview? = nil, render: Bool = true, scale: CGFloat = 1, completion: @escaping (DocumentWallpaperResult?) -> Void) -> DocumentCancellation {
        let input = DocumentWallpaperInput(data: data, size: size, pattern: pattern, render: render, scale: scale)
        guard input.isValid, let bytes = DocumentWire.encode(input) else {
            let cancellation = DocumentCancellation()
            DispatchQueue.global(qos: .userInitiated).async { if !cancellation.isCancelled { completion(nil) } }
            return cancellation
        }
        return parseNative(data: bytes, kind: .wallpaper, decode: { reply in
            guard let result = DocumentWire.decode(DocumentWallpaperResult.self, data: reply), result.isValid else { return nil }
            return result
        }, completion: completion)
    }
}
