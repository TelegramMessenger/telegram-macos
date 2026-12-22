import InstantPageRendering; import LoomAppKit
import ImageDecodeXPC
import DocumentXPC
import ImageIO
import QuickLookThumbnailing
import PlatformMac
import TelegramTheme
import ChatModeTypes
import TelegramCore

enum ChatInputStagedFilesView {
    static let height: CGFloat = 80, tile: CGFloat = 64
    static let icon: CGFloat = 40

    static func thumbnail(_ file: ChatCustomStagedFile, size: CGFloat, scale: CGFloat, completion: @escaping (CGImage?) -> Void) -> DocumentCancellation? {
        let pixels = size * scale
        if let format = DocumentFilePreview.format(extension: file.url.pathExtension, mimeType: (file.media as? TelegramMediaFile)?.mimeType)
            ?? DocumentFilePreview.format(extension: (file.name as NSString).pathExtension) {
            return DocumentFilePreview.prepare(at: file.url, formatHint: format, size: CGSize(width: pixels, height: pixels), raster: DocumentPreviewRenderer.raster) { image in
                DispatchQueue.main.async { completion(image) }
            }
        }
        if file.isImage {
            ImageDecodeClient.synchronousQueue.async {
                var image: CGImage?
                if let source = remoteImageSourceCreateWithURL(file.url as CFURL, nil) {
                    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels * 1.5]
                    image = remoteImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                }
                DispatchQueue.main.async { completion(image) }
            }
            return nil
        }
        if let symbol = ChatInputStagedFilesView.symbol(file) {
            completion(symbolImage(symbol, color: theme.colors.accent, size: 22))
            return nil
        }
        let fallback = {
            let workspace = Platform.current.workspace
            let iconSize = CGSize(width: 32, height: 32)
            if file.isLocal {
                completion(workspace.iconImage(forFile: file.url.path, pixelSize: iconSize)?.cgImage)
            } else if #available(macOS 11.0, *) {
                completion(workspace.iconImage(forFileExtension: (file.name as NSString).pathExtension, pixelSize: iconSize)?.cgImage)
            } else {
                completion(workspace.iconImage(forFile: "", pixelSize: iconSize)?.cgImage)
            }
        }
        if #available(macOS 10.15, *), file.isLocal {
            let request = QLThumbnailGenerator.Request(fileAt: file.url, size: NSMakeSize(size, size), scale: scale, representationTypes: .all)
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                DispatchQueue.main.async {
                    if let image = representation?.cgImage { completion(image) } else { fallback() }
                }
            }
        } else {
            fallback()
        }
        return nil
    }

    private static func symbol(_ file: ChatCustomStagedFile) -> String? {
        switch file.media {
        case is TelegramMediaMap: return "mappin.and.ellipse"
        case is TelegramMediaTodo: return "checklist"
        case let media as TelegramMediaFile where media.isMusic: return "music.note"
        default: return nil
        }
    }
}
