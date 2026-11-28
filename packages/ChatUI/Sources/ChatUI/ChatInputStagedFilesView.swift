import Localization
import ImageDecodeXPC
import DocumentXPC
import Cocoa
import AVFoundation
import QuickLookThumbnailing
import TGUIKit
import TelegramTheme
import ChatModeTypes
import LocalAnimations
import TelegramCore

final class ChatInputStagedFilesView: View {
    static let height: CGFloat = 80
    private static let tile: CGFloat = 64
    private static let wideTile: CGFloat = 200
    private static let icon: CGFloat = 40
    private static let spacing: CGFloat = 8
    private static let inset: CGFloat = 10

    private static func width(_ file: ChatCustomStagedFile) -> CGFloat {
        return file.isImage ? tile : wideTile
    }

    private final class TileView: Control {
        private let preview = View()
        private let nameView = TextView()
        private let infoView = TextView()
        private let removeButton = ImageButton()
        private(set) var file: ChatCustomStagedFile?
        var onRemove: ((Int) -> Void)?
        var onEdit: ((Int) -> Void)?
        private var thumbnailRequest: DocumentCancellation?
        private var loadedKey: String?
        private var loadedDuration: Double?

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            scaleOnClick = true
            layer?.cornerRadius = 12
            preview.layer?.cornerRadius = 12
            preview.layer?.masksToBounds = true
            preview.layer?.contentsGravity = .resizeAspectFill
            preview.isEventLess = true
            nameView.userInteractionEnabled = false
            nameView.isSelectable = false
            infoView.userInteractionEnabled = false
            infoView.isSelectable = false
            removeButton.autohighlight = false
            removeButton.scaleOnClick = true
            removeButton.layer?.cornerRadius = 10
            removeButton.setAccessibilityLabel(strings().chatInputStagedFilesViewRemove)
            addSubview(preview)
            addSubview(nameView)
            addSubview(infoView)
            addSubview(removeButton)
            removeButton.set(handler: { [weak self] _ in
                if let id = self?.file?.id {
                    self?.onRemove?(id)
                }
            }, for: .Click)
            set(handler: { [weak self] _ in
                if let file = self?.file, file.isImage {
                    self?.onEdit?(file.id)
                }
            }, for: .Click)
            contextMenu = { [weak self] in
                guard let self, let file = self.file else {
                    return nil
                }
                let menu = ContextMenu()
                if file.isImage {
                    menu.addItem(ContextMenuItem(strings().chatInputStagedFilesViewEdit, handler: { [weak self] in
                        self?.onEdit?(file.id)
                    }, itemImage: MenuAnimation.menu_edit.value))
                }
                if file.isLocal {
                    menu.addItem(ContextMenuItem(strings().chatInputStagedFilesViewShowInFinder, handler: {
                        NSWorkspace.shared.activateFileViewerSelecting([file.url])
                    }, itemImage: MenuAnimation.menu_show_in_finder.value))
                    menu.addItem(ContextSeparatorItem())
                }
                menu.addItem(ContextMenuItem(strings().chatInputStagedFilesViewRemove, handler: { [weak self] in
                    self?.onRemove?(file.id)
                }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
                return menu
            }
        }

        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit { thumbnailRequest?.cancel() }

        func update(_ file: ChatCustomStagedFile) {
            self.file = file
            setAccessibilityLabel(file.name)
            toolTip = file.name
            backgroundColor = theme.colors.grayText.withAlphaComponent(0.12)
            removeButton.backgroundColor = NSColor.black.withAlphaComponent(0.55)
            if let image = ChatInputChipsView.symbol("xmark", color: .white, size: 9, weight: .bold) {
                removeButton.set(image: image, for: .Normal)
            }
            removeButton.setFrameSize(NSMakeSize(20, 20))
            let key = file.isLocal ? file.url.path : "\(file.id)"
            if loadedKey != key {
                loadedDuration = nil
            }
            if file.isImage {
                nameView.isHidden = true
                infoView.isHidden = true
                preview.layer?.contentsGravity = .resizeAspectFill
            } else {
                nameView.isHidden = false
                infoView.isHidden = false
                preview.layer?.contentsGravity = .resizeAspect
                let textWidth = ChatInputStagedFilesView.wideTile - 12 - ChatInputStagedFilesView.icon - 10 - 26
                let name = TextViewLayout(.initialize(string: file.name, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .middle)
                name.measure(width: textWidth)
                nameView.update(name)
                let info = TextViewLayout(.initialize(string: TileView.info(file, duration: loadedDuration), color: theme.colors.grayText, font: .normal(.small)), maximumNumberOfLines: 1, truncationType: .end)
                info.measure(width: textWidth + 20)
                infoView.update(info)
                if file.isLocal, file.duration == nil, loadedDuration == nil, loadedKey != key, TileView.isTimed(file.url) {
                    let url = file.url
                    DispatchQueue.global(qos: .utility).async { [weak self] in
                        let seconds = CMTimeGetSeconds(AVURLAsset(url: url).duration)
                        DispatchQueue.main.async {
                            guard let self, self.file?.url == url, seconds.isFinite, seconds > 0 else {
                                return
                            }
                            self.loadedDuration = seconds
                            if let file = self.file {
                                self.update(file)
                            }
                        }
                    }
                }
            }
            guard loadedKey != key else {
                needsLayout = true
                return
            }
            loadedKey = key
            preview.layer?.contents = nil
            let scale = window?.backingScaleFactor ?? 2
            let size = file.isImage ? ChatInputStagedFilesView.tile : ChatInputStagedFilesView.icon
            thumbnailRequest?.cancel()
            thumbnailRequest = ChatInputStagedFilesView.thumbnail(file, size: size, scale: scale) { [weak self] image in
                guard let self, self.loadedKey == key else {
                    return
                }
                self.preview.layer?.contents = image
            }
            needsLayout = true
        }

        private static func isTimed(_ url: URL) -> Bool {
            return ["mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "aiff", "aif", "mp4", "mov", "m4v", "webm", "mkv", "avi"].contains(url.pathExtension.lowercased())
        }

        private static func info(_ file: ChatCustomStagedFile, duration loaded: Double?) -> String {
            if let map = file.media as? TelegramMediaMap {
                if let address = map.venue?.address, !address.isEmpty {
                    return address
                }
                return String(format: "%.5f, %.5f", map.latitude, map.longitude)
            }
            if let todo = file.media as? TelegramMediaTodo {
                return strings().chatInputStagedFilesViewItemCountOther(todo.items.count)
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
                parts.insert(ext.isEmpty ? strings().chatInputStagedFilesViewFile : ext, at: 0)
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

        override func layout() {
            super.layout()
            if nameView.isHidden {
                preview.frame = bounds
            } else {
                let icon = ChatInputStagedFilesView.icon
                preview.frame = NSMakeRect(12, floor((frame.height - icon) / 2), icon, icon)
                let x = preview.frame.maxX + 10
                let textHeight = nameView.frame.height + 2 + infoView.frame.height
                let y = floor((frame.height - textHeight) / 2)
                nameView.setFrameOrigin(NSMakePoint(x, y))
                infoView.setFrameOrigin(NSMakePoint(x, y + nameView.frame.height + 2))
            }
            removeButton.setFrameOrigin(NSMakePoint(frame.width - removeButton.frame.width - 4, 4))
        }
    }

    private let scrollView = HorizontalScrollView()
    private let documentView = View()
    private var tiles: [TileView] = []
    private(set) var files: [ChatCustomStagedFile] = []
    var onRemove: ((Int) -> Void)?
    var onEdit: ((Int) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scrollView.drawsBackground = false
        scrollView.background = .clear
        scrollView.hasHorizontalScroller = false
        scrollView.documentView = documentView
        addSubview(scrollView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        return true
    }

    func update(_ files: [ChatCustomStagedFile], animated: Bool) {
        let previous = self.files
        self.files = files
        let reused = Dictionary(tiles.compactMap { tile in tile.file.map { ($0.id, tile) } }, uniquingKeysWith: { first, _ in first })
        var next: [TileView] = []
        for file in files {
            let tile = reused[file.id] ?? {
                let tile = TileView(frame: NSMakeRect(0, 0, ChatInputStagedFilesView.width(file), ChatInputStagedFilesView.tile))
                tile.onRemove = { [weak self] id in
                    self?.onRemove?(id)
                }
                tile.onEdit = { [weak self] id in
                    self?.onEdit?(id)
                }
                documentView.addSubview(tile)
                return tile
            }()
            tile.update(file)
            next.append(tile)
        }
        let kept = Set(next.map { ObjectIdentifier($0) })
        for tile in tiles where !kept.contains(ObjectIdentifier(tile)) {
            performSubviewRemoval(tile, animated: animated, scale: true)
        }
        let added = next.filter { tile in !previous.contains(where: { $0.id == tile.file?.id }) }
        tiles = next
        layoutTiles(animated: animated)
        if animated {
            for tile in added {
                tile.layer?.animateScaleSpring(from: 0.5, to: 1, duration: 0.35)
                tile.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        }
        if files.count > previous.count {
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                self.scrollView.clipView.scroll(to: NSMakePoint(max(0, self.documentView.frame.width - self.scrollView.frame.width), 0), animated: animated)
            }
        }
    }

    private func layoutTiles(animated: Bool) {
        let tile = ChatInputStagedFilesView.tile
        let widths = tiles.map { view in view.file.map(ChatInputStagedFilesView.width) ?? tile }
        let width = ChatInputStagedFilesView.inset * 2 + widths.reduce(0, +) + CGFloat(max(0, tiles.count - 1)) * ChatInputStagedFilesView.spacing
        documentView.setFrameSize(NSMakeSize(max(width, scrollView.frame.width), ChatInputStagedFilesView.height))
        let y = floor((ChatInputStagedFilesView.height - tile) / 2) + 2
        var x = ChatInputStagedFilesView.inset
        for (index, view) in tiles.enumerated() {
            let frame = NSMakeRect(x, y, widths[index], tile)
            x += widths[index] + ChatInputStagedFilesView.spacing
            if animated, view.frame.width > 0 {
                view.change(pos: frame.origin, animated: true)
                view.setFrameSize(frame.size)
            } else {
                view.frame = frame
            }
        }
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        layoutTiles(animated: false)
    }

    private static func thumbnail(_ file: ChatCustomStagedFile, size: CGFloat, scale: CGFloat, completion: @escaping (CGImage?) -> Void) -> DocumentCancellation? {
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
            let icon = file.isLocal ? NSWorkspace.shared.icon(forFile: file.url.path) : NSWorkspace.shared.icon(forFileType: (file.name as NSString).pathExtension)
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
