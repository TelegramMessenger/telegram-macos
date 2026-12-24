import Foundation
import InputDataUI; import InstantPageRendering
import ImageDecodeXPC
import DocumentXPC
import LoomCore
import PlatformServices
import TelegramTheme
import ChatModeTypes
import TelegramCore

enum ChatInputStagedFilesView {
    static let height: CGFloat = 80, tile: CGFloat = 64
    static let icon: CGFloat = 40

    static func thumbnail(_ file: ChatCustomStagedFile, size: CGFloat, scale: CGFloat, completion: @escaping (LoomPixelImage?) -> Void) -> DocumentCancellation? {
        let pixels = size * scale
        if let format = DocumentFilePreview.format(extension: file.url.pathExtension, mimeType: (file.media as? TelegramMediaFile)?.mimeType)
            ?? DocumentFilePreview.format(extension: file.name.pathWithSingleSlashes.pathExtension) {
            return DocumentFilePreview.prepare(at: file.url, formatHint: format, size: CGSize(width: pixels, height: pixels), raster: DocumentPreviewRenderer.raster) { image in
                DispatchQueue.main.async { completion(image?.cgImage) }
            }
        }
        if file.isImage {
            ImageDecodeClient.synchronousQueue.async {
                let image = isolatedImageData(contentsOf: file.url).flatMap { isolatedCGImage(data: $0, maxPixelSize: Int(pixels * 1.5), sourceIdentity: isolatedFileIdentity(file.url, count: $0.count)) }
                DispatchQueue.main.async { completion(image) }
            }
            return nil
        }
        if let symbol = ChatInputStagedFilesView.symbol(file) {
            completion(Hosts.current.symbol(symbol, color: theme.colors.accent, size: 22, weight: .medium))
            return nil
        }
        let fallback = {
            let workspace = Platform.current.workspace
            let iconSize = CGSize(width: 32, height: 32)
            if file.isLocal {
                completion(workspace.iconImage(forFile: file.url.path, pixelSize: iconSize)?.cgImage)
            } else if #available(macOS 11.0, *) {
                completion(workspace.iconImage(forFileExtension: file.name.pathWithSingleSlashes.pathExtension, pixelSize: iconSize)?.cgImage)
            } else {
                completion(workspace.iconImage(forFile: "", pixelSize: iconSize)?.cgImage)
            }
        }
        if file.isLocal {
            Platform.current.workspace.thumbnail(for: file.url, size: CGSize(width: size, height: size), scale: scale) { thumbnail in
                if let image = thumbnail?.cgImage { completion(image) } else { fallback() }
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
