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
    private static let zeroWord = Data([0, 0, 0, 0])

    private let transport: WindowsClipboardTransport
    private let lock = NSLock()
    private var ownedSequence: UInt32?
    private var stagedOrder: [WindowsClipboardFormat] = []
    private var stagedData: [WindowsClipboardFormat: Data] = [:]
    private var isConcealed = false

    public init(transport: WindowsClipboardTransport) {
        self.transport = transport
    }

    public var changeCount: Int {
        Int(transport.sequenceNumber)
    }

    public var types: [PlatformPasteboardType] {
        var result: [PlatformPasteboardType] = []
        var seen = Set<PlatformPasteboardType>()
        for format in transport.availableFormats() {
            for type in format.pasteboardTypes where seen.insert(type).inserted {
                result.append(type)
            }
        }
        return result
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
        if currentTypes.contains(.fileURL) {
            let paths = filePaths
            guard transport.sequenceNumber == sequence else { return [] }
            let urls = paths?.compactMap(WindowsClipboardCodec.fileURL(from:)) ?? []
            if !urls.isEmpty { return urls.map { PlatformPasteboardItem(types: currentTypes, fileURL: $0) } }
        }
        return [PlatformPasteboardItem(types: currentTypes, fileURL: nil)]
    }

    @discardableResult
    public func clearContents() -> Int {
        declareTypes([])
    }

    @discardableResult
    public func declareTypes(_ types: [PlatformPasteboardType]) -> Int {
        let concealed = types.contains(.concealed)
        let entries = concealed ? Self.privacyEntries() : []
        let wrote = transport.write(entries, expecting: nil)
        let sequence = transport.sequenceNumber
        lock.lock()
        ownedSequence = wrote ? sequence : nil
        stagedOrder = []
        stagedData = [:]
        isConcealed = concealed
        lock.unlock()
        return Int(sequence)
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
            if ownedSequence != nil && !isMarked { pendingCommit = buildEntriesLocked() }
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
    public func setString(_ string: String, forType type: PlatformPasteboardType) -> Bool {
        guard string.utf8.count <= WindowsClipboardCodec.maxTextBytes else { return false }
        switch type {
        case .string:
            return commit(format: .unicodeText, data: WindowsClipboardCodec.encodeUnicodeText(string), marksConcealed: false)
        case .html:
            return commit(format: .html, data: WindowsClipboardCodec.encodeHTML(string), marksConcealed: false)
        case .url:
            guard let url = WindowsClipboardCodec.validClipboardURL(string),
                  let encoded = WindowsClipboardCodec.encodeURL(url) else { return false }
            return commit(format: .url, data: encoded, marksConcealed: false)
        case .fileURL:
            guard let url = URL(string: string),
                  let encoded = WindowsClipboardCodec.encodeDropFiles([url]) else { return false }
            return commit(format: .dropFiles, data: encoded, marksConcealed: false)
        case .concealed:
            return commit(format: .concealedMarker, data: Data(string.utf8), marksConcealed: true)
        default:
            return setData(Data(string.utf8), forType: type)
        }
    }

    @discardableResult
    public func setData(_ data: Data?, forType type: PlatformPasteboardType) -> Bool {
        guard let format = WindowsClipboardFormat(pasteboardType: type) else { return false }
        guard let data else {
            return commit(format: format, data: nil, marksConcealed: type == .concealed)
        }
        guard data.count <= WindowsClipboardCodec.maxPayloadBytes else { return false }
        switch type {
        case .string:
            guard data.count <= WindowsClipboardCodec.maxTextBytes,
                  let text = String(data: data, encoding: .utf8) else { return false }
            return commit(format: .unicodeText, data: WindowsClipboardCodec.encodeUnicodeText(text), marksConcealed: false)
        case .html:
            guard data.count <= WindowsClipboardCodec.maxTextBytes,
                  let html = String(data: data, encoding: .utf8) else { return false }
            return commit(format: .html, data: WindowsClipboardCodec.encodeHTML(html), marksConcealed: false)
        case .url:
            guard data.count <= WindowsClipboardCodec.maxTextBytes,
                  let raw = String(data: data, encoding: .utf8),
                  let url = WindowsClipboardCodec.validClipboardURL(raw),
                  let encoded = WindowsClipboardCodec.encodeURL(url) else { return false }
            return commit(format: .url, data: encoded, marksConcealed: false)
        case .fileURL:
            guard let raw = String(data: data, encoding: .utf8),
                  let url = URL(string: raw),
                  let encoded = WindowsClipboardCodec.encodeDropFiles([url]) else { return false }
            return commit(format: .dropFiles, data: encoded, marksConcealed: false)
        case .concealed:
            return commit(format: .concealedMarker, data: data, marksConcealed: true)
        default:
            return commit(format: format, data: data, marksConcealed: false)
        }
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
            guard let raw = transport.read(.html) else { return nil }
            return WindowsClipboardCodec.decodeHTML(raw)
        case .url:
            guard let raw = transport.read(.url), let url = WindowsClipboardCodec.decodeURL(raw) else { return nil }
            return url.absoluteString
        case .fileURL:
            guard let first = filePaths?.first, let url = WindowsClipboardCodec.fileURL(from: first) else { return nil }
            return url.absoluteString
        default:
            return data(forType: type).flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    public func data(forType type: PlatformPasteboardType) -> Data? {
        switch type {
        case .string:
            return string(forType: .string).map { Data($0.utf8) }
        case .html:
            return string(forType: .html).map { Data($0.utf8) }
        case .url:
            return string(forType: .url).map { Data($0.utf8) }
        case .fileURL:
            return string(forType: .fileURL).map { Data($0.utf8) }
        case .png:
            return firstValue([.png, .dibV5, .dib]) { format, raw in
                if format != .png { return WindowsClipboardCodec.decodeDIBToPNG(raw) }
                return !raw.isEmpty && raw.count <= WindowsClipboardCodec.maxPayloadBytes ? raw : nil
            }
        case PlatformPasteboardType("public.jpeg"):
            return firstValue([.jpeg, .jpegMIME]) { _, raw in
                !raw.isEmpty && raw.count <= WindowsClipboardCodec.maxPayloadBytes ? raw : nil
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
        let entries = Self.imageEntries(from: image)
        guard !entries.isEmpty else { return false }
        return replaceClipboard(with: entries, concealed: false)
    }

    @discardableResult
    public func writeFileURLs(_ urls: [URL]) -> Bool {
        guard let drop = WindowsClipboardCodec.encodeDropFiles(urls) else {
            _ = clearContents()
            return false
        }
        return replaceClipboard(with: [WindowsClipboardEntry(format: .dropFiles, data: drop)], concealed: false)
    }

    @discardableResult
    public func write(fileURLs: [URL], images: [PlatformImage]) -> Bool {
        var entries: [WindowsClipboardEntry] = []
        if let drop = WindowsClipboardCodec.encodeDropFiles(fileURLs) {
            entries.append(WindowsClipboardEntry(format: .dropFiles, data: drop))
        }
        if let first = images.first {
            entries.append(contentsOf: Self.imageEntries(from: first))
        }
        guard !entries.isEmpty else {
            if images.isEmpty { _ = clearContents() }
            return false
        }
        return replaceClipboard(with: entries, concealed: false)
    }

    private func replaceClipboard(with entries: [WindowsClipboardEntry], concealed: Bool) -> Bool {
        let payload = concealed ? entries + Self.privacyEntries() : entries
        guard transport.write(payload, expecting: nil) else {
            lock.lock()
            ownedSequence = nil
            stagedOrder = []
            stagedData = [:]
            isConcealed = false
            lock.unlock()
            return false
        }
        let sequence = transport.sequenceNumber
        lock.lock()
        ownedSequence = sequence
        stagedOrder = entries.map(\.format)
        stagedData = Dictionary(uniqueKeysWithValues: entries.map { ($0.format, $0.data) })
        isConcealed = concealed
        lock.unlock()
        return true
    }

    private func commit(format: WindowsClipboardFormat, data: Data?, marksConcealed: Bool) -> Bool {
        let sequenceBefore = transport.sequenceNumber
        lock.lock()
        let isPart = !stagedOrder.isEmpty && (data == nil || stagedOrder != [format])
        let isLate = isPart && ownedSequence != sequenceBefore
        if marksConcealed || !isLate { forgetReplacedCopyLocked(sequenceBefore) }
        let nextConcealed = isConcealed || marksConcealed
        isConcealed = nextConcealed
        guard !isLate else {
            lock.unlock()
            return false
        }
        var nextOrder = stagedOrder
        var nextData = stagedData
        if let data {
            if nextData[format] == nil {
                nextOrder.append(format)
            }
            nextData[format] = data
        } else {
            nextOrder.removeAll { $0 == format }
            nextData.removeValue(forKey: format)
        }
        var entries = nextOrder.compactMap { fmt in nextData[fmt].map { WindowsClipboardEntry(format: fmt, data: $0) } }
        if nextConcealed {
            entries.append(contentsOf: Self.privacyEntries())
        }
        lock.unlock()

        guard transport.write(entries, expecting: isPart ? sequenceBefore : nil) else { return false }
        let sequenceAfter = transport.sequenceNumber
        lock.lock()
        ownedSequence = sequenceAfter
        stagedOrder = nextOrder
        stagedData = nextData
        isConcealed = nextConcealed
        lock.unlock()
        return true
    }

    private func forgetReplacedCopyLocked(_ sequence: UInt32) {
        guard ownedSequence != sequence else { return }
        isConcealed = isConcealed && stagedOrder.isEmpty
        ownedSequence = nil
        stagedOrder = []
        stagedData = [:]
    }

    private func buildEntriesLocked() -> [WindowsClipboardEntry] {
        var entries = stagedOrder.compactMap { fmt in stagedData[fmt].map { WindowsClipboardEntry(format: fmt, data: $0) } }
        if isConcealed {
            entries.append(contentsOf: Self.privacyEntries())
        }
        return entries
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
