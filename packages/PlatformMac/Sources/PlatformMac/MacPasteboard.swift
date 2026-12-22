import AppKit
import PlatformServices

final class MacPasteboard: PlatformPasteboard {
    static let general = MacPasteboard(.general)
    fileprivate let pasteboard: NSPasteboard

    init(_ pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
    }

    var changeCount: Int {
        return pasteboard.changeCount
    }

    var types: [PlatformPasteboardType] {
        return (pasteboard.types ?? []).map { PlatformPasteboardType($0.rawValue) }
    }

    func clearContents() -> Int {
        return pasteboard.clearContents()
    }

    func declareTypes(_ types: [PlatformPasteboardType]) -> Int {
        return pasteboard.declareTypes(types.map(\.nativeType), owner: nil)
    }

    func addTypes(_ types: [PlatformPasteboardType]) -> Int {
        return pasteboard.addTypes(types.map(\.nativeType), owner: nil)
    }

    func setString(_ string: String, forType type: PlatformPasteboardType) -> Bool {
        return pasteboard.setString(string, forType: type.nativeType)
    }

    func setData(_ data: Data?, forType type: PlatformPasteboardType) -> Bool {
        return pasteboard.setData(data, forType: type.nativeType)
    }

    func string(forType type: PlatformPasteboardType) -> String? {
        return pasteboard.string(forType: type.nativeType)
    }

    func data(forType type: PlatformPasteboardType) -> Data? {
        return pasteboard.data(forType: type.nativeType)
    }

    func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType? {
        return pasteboard.availableType(from: types.map(\.nativeType)).map { PlatformPasteboardType($0.rawValue) }
    }

    var filePaths: [String]? {
        pasteboard.propertyList(forType: PlatformPasteboardType.fileNames.nativeType) as? [String]
    }

    var canReadImage: Bool {
        pasteboard.canReadItem(withDataConformingToTypes: NSImage.imageTypes)
    }

    var pasteboardItems: [PlatformPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map(PlatformPasteboardItem.init)
    }

    var hasString: Bool {
        return pasteboard.canReadObject(forClasses: [NSString.self], options: nil)
    }

    func writeFileURLs(_ urls: [URL]) -> Bool {
        pasteboard.clearContents()
        return pasteboard.writeObjects(urls.map { $0 as NSURL })
    }

    func write(fileURLs: [URL], images bitmaps: [PlatformBitmap]) -> Bool {
        let images = bitmaps.compactMap { $0.nativeBitmap }
        guard images.count == bitmaps.count else { return false }
        pasteboard.clearContents()
        let nativeImages = images.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        return pasteboard.writeObjects(fileURLs.map { $0 as NSURL } + nativeImages)
    }
}

extension PlatformPasteboardItem {
    init(_ item: NSPasteboardItem) {
        self.init(types: item.types.map { PlatformPasteboardType($0.rawValue) },
                  fileURL: item.string(forType: .fileURL).flatMap(URL.init(string:)))
    }
}

public extension PlatformPasteboard {
    @discardableResult func write(fileURLs: [URL], images: [CGImage]) -> Bool {
        write(fileURLs: fileURLs, images: images.map(MacBitmap.init))
    }

    @discardableResult func write(fileURL: URL, image: NSImage) -> Bool {
        if let board = (self as? MacPasteboard)?.pasteboard {
            board.clearContents()
            return board.writeObjects([fileURL as NSURL, image])
        }
        let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        return write(fileURLs: [fileURL], images: bitmap.map { [$0] } ?? [])
    }
}

public extension NSPasteboard {
    var platformPasteboard: PlatformPasteboard { MacPasteboard(self) }
}

public extension NSDraggingInfo {
    var platformPasteboard: PlatformPasteboard { draggingPasteboard.platformPasteboard }
}

public extension PlatformPasteboardType {
    var nativeType: NSPasteboard.PasteboardType { NSPasteboard.PasteboardType(rawValue) }

    func draggingItem(string: String) -> NSDraggingItem {
        let item = NSPasteboardItem()
        item.setString(string, forType: nativeType)
        return NSDraggingItem(pasteboardWriter: item)
    }
}

public extension NSDraggingSession {
    func enumeratePasteboardFrames(_ visit: @escaping (CGRect) -> Void) {
        enumerateDraggingItems(options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
            visit(item.draggingFrame)
        }
    }
}
