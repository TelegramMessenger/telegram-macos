import AppKit
import PlatformServices

final class MacPasteboard: PlatformPasteboard {
    static let general = MacPasteboard(.general)
    var temporaryDropRoot: URL? { FileManager.default.temporaryDirectory }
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

    func copyImage(_ image: PlatformImage) -> Bool {
        guard let native = image.cgImage else { return false }
        let bitmap = NSBitmapImageRep(cgImage: native)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return false }
        _ = clearContents()
        guard setData(png, forType: .png) else { return false }
        if let tiff = bitmap.tiffRepresentation {
            _ = setData(tiff, forType: .tiff)
        }
        return true
    }

    func write(fileURLs: [URL], images: [PlatformImage]) -> Bool {
        pasteboard.clearContents()
        let images = images.compactMap { image in image.cgImage.map { NSImage(cgImage: $0, size: image.size) } }
        return pasteboard.writeObjects(fileURLs.map { $0 as NSURL } + images)
    }
}

extension PlatformPasteboardItem {
    init(_ item: NSPasteboardItem) {
        self.init(types: item.types.map { PlatformPasteboardType($0.rawValue) },
                  fileURL: item.string(forType: .fileURL).flatMap(URL.init(string:)))
    }
}

public extension NSPasteboard {
    var platformPasteboard: PlatformPasteboard { MacPasteboard(self) }
}

public extension PlatformPasteboardType {
    var nativeType: NSPasteboard.PasteboardType { NSPasteboard.PasteboardType(rawValue) }
}

public extension String {
    func pasteboardItem(_ type: NSPasteboard.PasteboardType) -> NSPasteboardWriting {
        let item = NSPasteboardItem()
        item.setString(self, forType: type)
        return item
    }
}

public extension NSDraggingSession {
    func enumeratePasteboardFrames(_ visit: @escaping (CGRect) -> Void) {
        enumerateDraggingItems(options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
            visit(item.draggingFrame)
        }
    }
}
