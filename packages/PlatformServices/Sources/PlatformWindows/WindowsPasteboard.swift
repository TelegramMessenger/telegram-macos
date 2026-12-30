import Foundation
import PlatformServices

public struct WindowsClipboardEntry: Equatable {
    public let format: WindowsClipboardFormat
    public let data: Data

    public init(format: WindowsClipboardFormat, data: Data) {
        self.format = format
        self.data = data
    }
}

public protocol WindowsClipboardTransport: AnyObject {
    var sequenceNumber: UInt32 { get }
    func availableFormats() -> [WindowsClipboardFormat]
    func read(_ format: WindowsClipboardFormat) -> Data?
    func write(_ entries: [WindowsClipboardEntry], expecting sequence: UInt32?) -> Bool
}

public final class WindowsPasteboard: PlatformPasteboard {
    private static let bitmaps: [WindowsClipboardFormat] = [.dibV5, .dib]
    private static let zeroWord = Data([0, 0, 0, 0])

    private let transport: WindowsClipboardTransport
    private let lock = NSLock()
    private var ownedSequence: UInt32?
    private var staged: [WindowsClipboardEntry] = []
    private var isConcealed = false

    public init(transport: WindowsClipboardTransport) {
        self.transport = transport
    }

    public var changeCount: Int {
        Int(transport.sequenceNumber)
    }

    public var types: [PlatformPasteboardType] {
        var seen = Set<PlatformPasteboardType>()
        return transport.availableFormats().flatMap(\.pasteboardTypes).filter { seen.insert($0).inserted }
    }

    public var hasString: Bool {
        let formats = transport.availableFormats()
        return formats.contains(.unicodeText) || formats.contains(.text)
    }

    public var canReadImage: Bool {
        transport.availableFormats().contains(where: \.isImageFormat)
    }

    public var filePaths: [String]? {
        guard let raw = transport.read(.dropFiles) else { return nil }
        let paths = WindowsClipboardCodec.decodeDropFiles(raw)
        return paths.isEmpty ? nil : paths
    }

    public var pasteboardItems: [PlatformPasteboardItem] {
        let sequence = transport.sequenceNumber
        let currentTypes = types
        guard !currentTypes.isEmpty, transport.sequenceNumber == sequence else { return [] }
        var paths: [String]?
        if currentTypes.contains(.fileURL) {
            paths = filePaths
            guard transport.sequenceNumber == sequence else { return [] }
        }
        return PlatformPasteboardItem.items(types: currentTypes, files: paths?.compactMap(WindowsClipboardCodec.fileURL(from:)) ?? [])
    }

    @discardableResult
    public func declareTypes(_ types: [PlatformPasteboardType]) -> Int {
        let concealed = types.contains(.concealed)
        _ = publish([], isConcealed: concealed)
        return changeCount
    }

    @discardableResult
    public func write(_ contents: [(PlatformPasteboardType, Data)]) -> Bool {
        let entries = contents.compactMap(Self.entry), text = entries.filter { $0.format == .unicodeText }
        let isConcealed = contents.contains { $0.0 == .concealed }
        let wrote = publish(entries, isConcealed: isConcealed) || !text.isEmpty && publish(text, isConcealed: isConcealed)
        return wrote && entries.count == contents.count
    }

    private func publish(_ entries: [WindowsClipboardEntry], isConcealed: Bool) -> Bool {
        let wrote = transport.write(isConcealed ? entries + Self.privacyEntries() : entries, expecting: nil)
        let sequence = wrote ? transport.sequenceNumber : nil
        lock.lock()
        ownedSequence = sequence
        staged = wrote ? entries : []
        self.isConcealed = isConcealed
        lock.unlock()
        return wrote
    }

    @discardableResult
    public func addTypes(_ types: [PlatformPasteboardType]) -> Int {
        let sequenceBefore = transport.sequenceNumber
        let addsConcealed = types.contains(.concealed)
        let isMarked = addsConcealed && transport.availableFormats().contains(.excludeFromMonitor)
        var pendingCommit: [WindowsClipboardEntry]?
        lock.lock()
        if addsConcealed {
            forgetReplacedCopyLocked(sequenceBefore)
            isConcealed = true
            if ownedSequence != nil && !isMarked { pendingCommit = staged + Self.privacyEntries() }
        }
        lock.unlock()
        if let entries = pendingCommit {
            if transport.write(entries, expecting: sequenceBefore) {
                let updated = transport.sequenceNumber
                lock.lock()
                ownedSequence = updated
                lock.unlock()
                return Int(updated)
            }
        }
        return Int(transport.sequenceNumber)
    }

    @discardableResult
    public func setData(_ data: Data?, forType type: PlatformPasteboardType) -> Bool {
        guard let format = WindowsClipboardFormat(pasteboardType: type) else { return false }
        guard let data else { return commit(format: format, data: nil, marksConcealed: type == .concealed) }
        guard let entry = Self.entry(type, data) else { return false }
        return commit(format: entry.format, data: entry.data, marksConcealed: type == .concealed)
    }

    private static func entry(_ type: PlatformPasteboardType, _ data: Data) -> WindowsClipboardEntry? {
        guard let format = WindowsClipboardFormat(pasteboardType: type), data.count <= WindowsClipboardCodec.maxPayloadBytes else { return nil }
        guard [.string, .html, .url, .fileURL].contains(type) else { return WindowsClipboardEntry(format: format, data: data) }
        guard type == .fileURL || data.count <= WindowsClipboardCodec.maxTextBytes, let text = String(data: data, encoding: .utf8) else { return nil }
        let encoded: Data?
        switch type {
        case .string: encoded = WindowsClipboardCodec.encodeUnicodeText(text)
        case .html:
            let html = WindowsClipboardCodec.encodeHTML(text)
            encoded = html.isEmpty ? nil : html
        case .url: encoded = WindowsClipboardCodec.validClipboardURL(text).flatMap(WindowsClipboardCodec.encodeURL)
        default: encoded = URL(string: text).flatMap { WindowsClipboardCodec.encodeDropFiles([$0]) }
        }
        return encoded.map { WindowsClipboardEntry(format: format, data: $0) }
    }

    private func firstValue<Value>(_ formats: [WindowsClipboardFormat], decode: (WindowsClipboardFormat, Data) -> Value?) -> Value? {
        let sequence = transport.sequenceNumber
        for format in formats {
            if let raw = transport.read(format), let value = decode(format, raw) { return value }
            guard transport.sequenceNumber == sequence else { return nil }
        }
        return nil
    }

    public func string(forType type: PlatformPasteboardType) -> String? {
        switch type {
        case .string:
            return firstValue([.unicodeText, .text]) { format, raw in
                format == .unicodeText ? WindowsClipboardCodec.decodeUnicodeText(raw) : WindowsClipboardCodec.decodeANSIText(raw)
            }
        case .html:
            return transport.read(.html).flatMap(WindowsClipboardCodec.decodeHTML)
        case .url:
            return transport.read(.url).flatMap(WindowsClipboardCodec.decodeURL)?.absoluteString
        case .fileURL:
            return filePaths?.first.flatMap(WindowsClipboardCodec.fileURL(from:))?.absoluteString
        default:
            return data(forType: type).flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    public func deferredPNG() -> (() -> Data?)? {
        let sequence = transport.sequenceNumber
        let formats = transport.availableFormats()
        guard !formats.isEmpty && formats.allSatisfy(Self.bitmaps.contains) else { return nil }
        for format in Self.bitmaps where formats.contains(format) {
            guard sequence == transport.sequenceNumber else { break }
            guard let raw = transport.read(format) else { continue }
            if format == .dib || formats.count == 1 { return { WindowsClipboardCodec.decodeDIBToPNG(raw) } }
            if let convert = WindowsClipboardCodec.preparedBitmap(raw) { return convert }
        }
        return { nil }
    }

    public func data(forType type: PlatformPasteboardType) -> Data? {
        switch type {
        case .string, .html, .url, .fileURL:
            return string(forType: type).map { Data($0.utf8) }
        case .png, PlatformPasteboardType("public.jpeg"):
            let formats: [WindowsClipboardFormat] = type == .png ? [.png] + Self.bitmaps : [.jpeg, .jpegMIME]
            return firstValue(formats) { format, raw in
                if Self.bitmaps.contains(format) { return WindowsClipboardCodec.decodeDIBToPNG(raw) }
                return !raw.isEmpty && raw.count <= WindowsClipboardCodec.maxPayloadBytes ? raw : nil
            }
        default:
            guard let format = WindowsClipboardFormat(pasteboardType: type),
                  let raw = transport.read(format),
                  raw.count <= WindowsClipboardCodec.maxPayloadBytes else { return nil }
            return raw
        }
    }

    public func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType? {
        let present = Set(self.types)
        return types.first { present.contains($0) }
    }

    @discardableResult
    public func copyImage(_ image: PlatformImage) -> Bool {
        write(fileURLs: [], images: [image])
    }

    @discardableResult
    public func write(fileURLs: [URL], images: [PlatformImage]) -> Bool {
        var entries: [WindowsClipboardEntry] = []
        guard let drop = WindowsClipboardCodec.dropFileData(fileURLs) else { return false }
        if !drop.isEmpty {
            entries.append(WindowsClipboardEntry(format: .dropFiles, data: drop))
        }
        if let first = images.first {
            entries.append(contentsOf: Self.imageEntries(from: first))
        }
        guard !entries.isEmpty else {
            if images.isEmpty { _ = clearContents() }
            return false
        }
        return publish(entries, isConcealed: false)
    }

    private func commit(format: WindowsClipboardFormat, data: Data?, marksConcealed: Bool) -> Bool {
        let sequenceBefore = transport.sequenceNumber
        lock.lock()
        let replacesOnlyFormat = staged.count == 1 && staged.first?.format == format
        let isPart = !staged.isEmpty && (data == nil || !replacesOnlyFormat)
        let isLate = isPart && ownedSequence != sequenceBefore
        if marksConcealed || !isLate { forgetReplacedCopyLocked(sequenceBefore) }
        let nextConcealed = isConcealed || marksConcealed
        isConcealed = nextConcealed
        guard !isLate else {
            lock.unlock()
            return false
        }
        var next = staged
        if let data {
            let entry = WindowsClipboardEntry(format: format, data: data)
            if let index = next.firstIndex(where: { $0.format == format }) {
                next[index] = entry
            } else {
                next.append(entry)
            }
        } else {
            next.removeAll { $0.format == format }
        }
        let entries = nextConcealed ? next + Self.privacyEntries() : next
        lock.unlock()

        guard transport.write(entries, expecting: isPart ? sequenceBefore : nil) else { return false }
        let sequenceAfter = transport.sequenceNumber
        lock.lock()
        ownedSequence = sequenceAfter
        staged = next
        isConcealed = nextConcealed
        lock.unlock()
        return true
    }

    private func forgetReplacedCopyLocked(_ sequence: UInt32) {
        guard ownedSequence != sequence else { return }
        isConcealed = isConcealed && staged.isEmpty
        ownedSequence = nil
        staged = []
    }

    private static func privacyEntries() -> [WindowsClipboardEntry] {
        [
            WindowsClipboardEntry(format: .excludeFromMonitor, data: Data()),
            WindowsClipboardEntry(format: .canIncludeInHistory, data: zeroWord),
            WindowsClipboardEntry(format: .canUploadToCloud, data: zeroWord),
        ]
    }

    private static func imageEntries(from image: PlatformImage) -> [WindowsClipboardEntry] {
        let fitsBitmap = WindowsClipboardCodec.dibPixelByteCount(width: image.width, height: image.height) != nil
        guard image.height > 0, image.width <= WindowsClipboardCodec.maxImagePixels / image.height,
              let pixels = image.pixels(width: image.width, height: image.height, colorSpace: .sRGB)
                ?? image.pixels(width: image.width, height: image.height)
                ?? image.pixels else { return [] }
        var entries: [WindowsClipboardEntry] = []
        if let png = PlatformPNG.encode(width: image.width, height: image.height, pixels: pixels, compressed: !fitsBitmap),
           png.count <= WindowsClipboardCodec.maxPayloadBytes {
            entries.append(WindowsClipboardEntry(format: .png, data: png))
        }
        if let dib = WindowsClipboardCodec.encodeDIB(width: image.width, height: image.height, premultipliedRGBA: pixels.premultipliedRGBA) {
            entries.append(WindowsClipboardEntry(format: .dib, data: dib))
        }
        return entries
    }
}
