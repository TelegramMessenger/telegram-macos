import Foundation
import PlatformServices

public protocol DesktopClipboardBus: AnyObject {
    var formats: [String] { get }
    func observeOtherOwners(_ handler: @escaping (_ formats: [String]) -> Void) -> PlatformObservation
    func read(_ format: String, limit: Int) -> Data?
    func offer(_ contents: [DesktopClipboardContent]) -> Bool
    func release()
}

public final class DesktopPasteboard: PlatformPasteboard {
    private static var pasted: () -> Void = {}

    public func onPaste(_ follow: (@escaping @convention(c) () -> Void) -> Void, _ handler: @escaping (PlatformPasteboardReading) -> Void) {
        Self.pasted = { [weak self] in self.map(handler) }
        follow { DesktopPasteboard.pasted() }
    }

    private struct Copied {
        var declared: [PlatformPasteboardType] = []
        var data: [PlatformPasteboardType: Data] = [:]
        var files: [URL] = []

        var isEmpty: Bool { data.isEmpty && files.isEmpty }
        var links: DesktopClipboardLinks {
            DesktopClipboardLinks(files: files, web: data[.url].flatMap { String(data: $0, encoding: .utf8) }.flatMap(URL.init(string:)).map { [$0] } ?? [])
        }
        var contents: [DesktopClipboardContent] {
            links.contents + declared.filter { $0 != .url }.flatMap { type in
                DesktopClipboardFormat.contents(data[type], for: type)
            }
        }

        mutating func set(_ value: Data?, for type: PlatformPasteboardType) {
            if !declared.contains(type) { declared.append(type) }
            if type == .fileURL {
                files = value.flatMap { DesktopFileURI.fileURL(String(decoding: $0, as: UTF8.self), isDirectory: $0.last == UInt8(ascii: "/")) }.map { [$0] } ?? []
            } else {
                data[type] = value
            }
        }
    }

    private struct Offered {
        let formats: [String]
        var links: DesktopClipboardLinks?
    }

    private enum Owner {
        case app(Copied)
        case other(Offered)
    }

    private static let linkLimit = 1 << 20
    private static let dataLimit = 1 << 28

    private let bus: DesktopClipboardBus
    private let encodePNG: (PlatformImage) -> Data?
    private let schedule: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var owner = Owner.other(Offered(formats: []))
    private var count = 0
    private var isScheduled = false
    private var observation: PlatformObservation?

    public init(bus: DesktopClipboardBus, encodePNG: @escaping (PlatformImage) -> Data?,
                schedule: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.bus = bus
        self.encodePNG = encodePNG
        self.schedule = schedule
        observation = bus.observeOtherOwners { [weak self] in self?.taken($0) }
        let formats = bus.formats
        lock.withLock {
            if count == 0 { owner = .other(Offered(formats: formats)) }
        }
    }

    deinit { observation?.cancel() }

    public var changeCount: Int { lock.withLock { count } }

    public var types: [PlatformPasteboardType] { itemContents.types }

    private var itemContents: (types: [PlatformPasteboardType], files: [URL]) {
        let (owner, turn) = lock.withLock { (self.owner, count) }
        switch owner {
        case let .app(copied):
            return (copied.declared, copied.files)
        case let .other(offered):
            guard let links = links(for: offered, turn: turn) else { return ([], []) }
            let found = (links.files.isEmpty ? [] : [.fileURL, .fileNames]) + (links.web.isEmpty ? [] : [.url])
                + offered.formats.compactMap(DesktopClipboardFormat.pasteboardType)
            let types = found.reduce(into: [PlatformPasteboardType]()) { if !$0.contains($1) { $0.append($1) } }
            return (types, links.files)
        }
    }

    public var filePaths: [String]? {
        let (owner, turn) = lock.withLock { (self.owner, count) }
        guard let files = links(for: owner, turn: turn)?.files else { return nil }
        return files.isEmpty ? nil : files.map(\.path)
    }

    public var pasteboardItems: [PlatformPasteboardItem] {
        let (types, files) = itemContents
        if !files.isEmpty { return files.map { PlatformPasteboardItem(types: types, fileURL: $0) } }
        return types.isEmpty ? [] : [PlatformPasteboardItem(types: types, fileURL: nil)]
    }

    public var hasString: Bool { availableType(from: [.string]) != nil }
    public var canReadImage: Bool { availableType(from: DesktopClipboardFormat.images) != nil }

    public func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType? {
        let (owner, turn) = lock.withLock { (self.owner, count) }
        switch owner {
        case let .app(copied):
            return types.first { $0 == .fileURL || $0 == .fileNames ? !copied.files.isEmpty : copied.data[$0] != nil }
        case let .other(offered):
            var resolved = offered.links
            for type in types {
                switch type {
                case .fileURL, .fileNames, .url:
                    if resolved == nil { resolved = links(for: offered, turn: turn) }
                    guard let resolved else { return nil }
                    if type == .url ? !resolved.web.isEmpty : !resolved.files.isEmpty { return type }
                default:
                    if !DesktopClipboardFormat.offered(offered.formats, for: type).isEmpty { return type }
                }
            }
            return nil
        }
    }

    public func string(forType type: PlatformPasteboardType) -> String? {
        read(type, link: { $0 }) { DesktopClipboardFormat.text($0, format: $1) }
    }

    public func data(forType type: PlatformPasteboardType) -> Data? {
        read(type, link: { Data($0.utf8) }) { data, format in
            guard type == .string || type == .html, DesktopClipboardFormat.charset(format, data: data) != nil else { return data }
            return DesktopClipboardFormat.text(data, format: format).map { Data($0.utf8) }
        }
    }

    public func clearContents() -> Int { replace(Copied()) }
    public func declareTypes(_ types: [PlatformPasteboardType]) -> Int { replace(Copied(declared: types)) }

    public func addTypes(_ types: [PlatformPasteboardType]) -> Int {
        lock.withLock {
            guard case var .app(copied) = owner else { return 0 }
            for type in types where !copied.declared.contains(type) { copied.declared.append(type) }
            owner = .app(copied)
            return count
        }
    }

    public func setString(_ string: String, forType type: PlatformPasteboardType) -> Bool {
        setData(Data(string.utf8), forType: type)
    }

    public func setData(_ data: Data?, forType type: PlatformPasteboardType) -> Bool {
        let isOwner: Bool = lock.withLock {
            guard case var .app(copied) = owner else { return false }
            copied.set(data, for: type)
            owner = .app(copied)
            return true
        }
        if isOwner { scheduleOffer() }
        return isOwner
    }

    public func writeFileURLs(_ urls: [URL]) -> Bool { write(fileURLs: urls, images: []) }

    public func copyImage(_ image: PlatformImage) -> Bool { write(fileURLs: [], images: [image]) }

    public func write(fileURLs: [URL], images: [PlatformImage]) -> Bool {
        let files = fileURLs.filter(\.isFileURL)
        var copied = Copied(declared: files.isEmpty ? [] : [.fileURL], files: files)
        if let png = images.first.flatMap(encodePNG) { copied.set(png, for: .png) }
        guard !copied.isEmpty else { return false }
        _ = replace(copied)
        return true
    }

    private func replace(_ copied: Copied) -> Int {
        let count: Int = lock.withLock {
            owner = .app(copied)
            self.count += 1
            return self.count
        }
        scheduleOffer()
        return count
    }

    private func scheduleOffer() {
        let isFirst: Bool = lock.withLock {
            defer { isScheduled = true }
            return !isScheduled
        }
        if isFirst { schedule { [weak self] in self?.offer() } }
    }

    private func offer() {
        let (copied, turn): (Copied?, Int) = lock.withLock {
            isScheduled = false
            if case let .app(copied) = owner { return (copied, count) }
            return (nil, count)
        }
        guard let copied = copied else { return }
        guard !copied.isEmpty else { return bus.release() }
        guard !bus.offer(copied.contents) else { return }
        let formats = bus.formats
        lock.withLock {
            guard count == turn, !isScheduled else { return }
            owner = .other(Offered(formats: formats))
            count += 1
        }
    }

    private func taken(_ formats: [String]) {
        lock.withLock {
            if isScheduled, case let .app(copied) = owner, !copied.isEmpty { return }
            owner = .other(Offered(formats: formats))
            count += 1
        }
    }

    private func links(for owner: Owner, turn: Int) -> DesktopClipboardLinks? {
        switch owner {
        case let .app(copied): return copied.links
        case let .other(offered): return links(for: offered, turn: turn)
        }
    }

    private func links(for offered: Offered, turn: Int) -> DesktopClipboardLinks? {
        if let links = offered.links { return links }
        var result: DesktopClipboardLinks?
        for format in DesktopClipboardFormat.links(offered.formats) {
            guard changeCount == turn else { return nil }
            guard let data = bus.read(format, limit: Self.linkLimit) else { continue }
            let links = DesktopClipboardLinks(data, format: format)
            result = links
            if !links.files.isEmpty || !links.web.isEmpty { break }
        }
        guard let result else { return changeCount == turn ? DesktopClipboardLinks() : nil }
        return lock.withLock {
            guard count == turn else { return nil }
            owner = .other(Offered(formats: offered.formats, links: result))
            return result
        }
    }

    private func read<T>(_ type: PlatformPasteboardType, link: (String) -> T, _ decode: (Data, String) -> T?) -> T? {
        let (owner, turn) = lock.withLock { (self.owner, count) }
        if type == .url || type == .fileURL {
            guard let links = links(for: owner, turn: turn) else { return nil }
            if let url = type == .url ? links.web.first : links.files.first {
                return link(url.absoluteString)
            }
        }
        switch owner {
        case let .app(copied):
            return copied.data[type].flatMap { decode($0, "") }
        case let .other(offered):
            for format in DesktopClipboardFormat.offered(offered.formats, for: type) {
                let value = bus.read(format, limit: Self.dataLimit).flatMap { decode($0, format) }
                guard changeCount == turn else { return nil }
                if let value = value { return value }
            }
            return nil
        }
    }
}
