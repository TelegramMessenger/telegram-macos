import Localization
import ImageDecodeXPC
import DocumentXPC
import Cocoa
import QuickLookThumbnailing
import UniformTypeIdentifiers
import TGUIKit
import TelegramTheme
import ChatModeTypes
import LocalAnimations
import TelegramCore

enum ChatInputStagedFilesView {
    static let height: CGFloat = 80
    static let tile: CGFloat = 64
    static let wideTile: CGFloat = 200
    static let icon: CGFloat = 40

    static func width(_ file: ChatCustomStagedFile) -> CGFloat {
        return file.isImage ? tile : wideTile
    }

    enum TileView {
        static func menu(_ file: ChatCustomStagedFile, edit: @escaping (Int) -> Void, remove: @escaping (Int) -> Void) -> ContextMenu {
            let menu = ContextMenu()
            if file.isImage {
                menu.addItem(ContextMenuItem(L.chat.inputStagedFilesViewEdit, handler: {
                    edit(file.id)
                }, itemImage: MenuAnimation.menu_edit.value))
            }
            if file.isLocal {
                menu.addItem(ContextMenuItem(L.chat.inputStagedFilesViewShowInFinder, handler: {
                    NSWorkspace.shared.activateFileViewerSelecting([file.url])
                }, itemImage: MenuAnimation.menu_show_in_finder.value))
                menu.addItem(ContextSeparatorItem())
            }
            menu.addItem(ContextMenuItem(L.chat.inputStagedFilesViewRemove, handler: {
                remove(file.id)
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
            return menu
        }

        static func isTimed(_ url: URL) -> Bool {
            return ["mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "aiff", "aif", "mp4", "mov", "m4v", "webm", "mkv", "avi"].contains(url.pathExtension.lowercased())
        }

        static func info(_ file: ChatCustomStagedFile, duration loaded: Double?) -> String {
            if let map = file.media as? TelegramMediaMap {
                if let address = map.venue?.address, !address.isEmpty {
                    return address
                }
                return String(format: "%.5f, %.5f", map.latitude, map.longitude)
            }
            if let todo = file.media as? TelegramMediaTodo {
                return L.chat.inputStagedFilesViewItemCount(todo.items.count)
            }
            var parts: [String] = []
            if let duration = file.duration ?? loaded, duration > 0 {
                parts.append(TileView.duration(duration))
            }
            if file.size > 0 {
                parts.append(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
            }
            let ext = (file.name as NSString).pathExtension.uppercased()
            if parts.isEmpty || !ext.isEmpty {
                parts.insert(ext.isEmpty ? L.chat.inputStagedFilesViewFile : ext, at: 0)
            }
            return parts.joined(separator: " · ")
        }

        private static func duration(_ seconds: Double) -> String {
            let total = Int(seconds.rounded())
            if total >= 3600 {
                return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
            }
            return String(format: "%d:%02d", total / 60, total % 60)
        }
    }

    static func thumbnail(_ file: ChatCustomStagedFile, size: CGFloat, scale: CGFloat, completion: @escaping (CGImage?) -> Void) -> DocumentCancellation? {
        let pixels = size * scale
        if let format = DocumentFilePreview.format(extension: file.url.pathExtension, mimeType: (file.media as? TelegramMediaFile)?.mimeType)
            ?? DocumentFilePreview.format(extension: (file.name as NSString).pathExtension) {
            return DocumentFilePreview.prepare(at: file.url, formatHint: format, size: CGSize(width: pixels, height: pixels)) { image in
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
                DispatchQueue.main.async {
                    completion(image)
                }
            }
            return nil
        }
        if let symbol = ChatInputStagedFilesView.symbol(file) {
            completion(ChatInputChipsView.symbol(symbol, color: theme.colors.accent, size: 22, weight: .medium))
            return nil
        }
        let fallback = {
            let icon: NSImage
            if file.isLocal {
                icon = NSWorkspace.shared.icon(forFile: file.url.path)
            } else if #available(macOS 11.0, *) {
                icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: (file.name as NSString).pathExtension) ?? .data)
            } else {
                icon = NSWorkspace.shared.icon(forFile: "")
            }
            completion(icon.cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
        if #available(macOS 10.15, *), file.isLocal {
            let request = QLThumbnailGenerator.Request(fileAt: file.url, size: NSMakeSize(size, size), scale: scale, representationTypes: .all)
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                DispatchQueue.main.async {
                    if let image = representation?.cgImage {
                        completion(image)
                    } else {
                        fallback()
                    }
                }
            }
        } else {
            fallback()
        }
        return nil
    }

    private static func symbol(_ file: ChatCustomStagedFile) -> String? {
        switch file.media {
        case is TelegramMediaMap:
            return "mappin.and.ellipse"
        case is TelegramMediaTodo:
            return "checklist"
        case let media as TelegramMediaFile where media.isMusic:
            return "music.note"
        default:
            return nil
        }
    }
}
