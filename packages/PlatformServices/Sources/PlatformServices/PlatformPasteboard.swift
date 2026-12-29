import Foundation

public struct PlatformPasteboardType: RawRepresentable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.init(rawValue: rawValue) }

    public static let fileNames = PlatformPasteboardType("NSFilenamesPboardType")
    public static let string = PlatformPasteboardType("public.utf8-plain-text")
    public static let rtf = PlatformPasteboardType("public.rtf")
    public static let rtfd = PlatformPasteboardType("com.apple.flat-rtfd")
    public static let html = PlatformPasteboardType("public.html")
    public static let png = PlatformPasteboardType("public.png")
    public static let tiff = PlatformPasteboardType("public.tiff")
    public static let pdf = PlatformPasteboardType("com.adobe.pdf")
    public static let fileURL = PlatformPasteboardType("public.file-url")
    public static let url = PlatformPasteboardType("public.url")
    public static let concealed = PlatformPasteboardType("org.nspasteboard.ConcealedType")
}

public struct PlatformPasteboardItem {
    public let types: [PlatformPasteboardType]
    public let fileURL: URL?

    package static func items(types: [PlatformPasteboardType], files: [URL]) -> [Self] {
        if !files.isEmpty { return files.map { Self(types: types, fileURL: $0) } }
        return types.isEmpty ? [] : [Self(types: types, fileURL: nil)]
    }

    public init(types: [PlatformPasteboardType], fileURL: URL?) {
        self.types = types
        self.fileURL = fileURL
    }
}

public protocol PlatformPasteboardReading {
    var filePaths: [String]? { get }
    func string(forType type: PlatformPasteboardType) -> String?
    func data(forType type: PlatformPasteboardType) -> Data?
    func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType?
}

public extension PlatformPasteboardReading {
    var richText: (type: PlatformPasteboardType, data: Data)? {
        let found = [PlatformPasteboardType.rtfd, .rtf, .html].lazy.compactMap { type in data(forType: type).map { (type: type, data: $0) } }.first { _ in true }
        guard let found, found.type == .rtf, [#"\trowd"#, #"\listtext"#].contains(where: { found.data.range(of: Data($0.utf8)) != nil }),
              let html = data(forType: .html) else { return found }
        return (.html, html)
    }

    var pictureWithoutText: (() -> Data?)? {
        let board = self as? PlatformPasteboard
        let count = board?.changeCount
        guard (string(forType: .string) ?? "").allSatisfy(\.isWhitespace) else { return nil }
        let types = [PlatformPasteboardType.png, PlatformPasteboardType("public.jpeg"), PlatformPasteboardType("org.webmproject.webp")]
        guard let board, let count else {
            guard let type = availableType(from: types) else { return nil }
            return { data(forType: type) }
        }
        let offered = types.filter { board.changeCount == count && board.availableType(from: [$0]) != nil }
        guard !offered.isEmpty, board.changeCount == count else { return nil }
        return {
            for type in offered {
                guard board.changeCount == count else { return nil }
                if let data = board.data(forType: type), !data.isEmpty { return data }
            }
            return nil
        }
    }
}

public protocol PlatformPasteboard: AnyObject, PlatformPasteboardReading {
    var temporaryDropRoot: URL? { get }
    func deferredPNG() -> (() -> Data?)?
    var pasteboardItems: [PlatformPasteboardItem] { get }
    var canReadImage: Bool { get }
    var changeCount: Int { get }
    var types: [PlatformPasteboardType] { get }
    @discardableResult func clearContents() -> Int
    @discardableResult func declareTypes(_ types: [PlatformPasteboardType]) -> Int
    @discardableResult func addTypes(_ types: [PlatformPasteboardType]) -> Int
    @discardableResult func setString(_ string: String, forType type: PlatformPasteboardType) -> Bool
    @discardableResult func setData(_ data: Data?, forType type: PlatformPasteboardType) -> Bool
    var hasString: Bool { get }
    @discardableResult func copyImage(_ image: PlatformImage) -> Bool
    @discardableResult func writeFileURLs(_ urls: [URL]) -> Bool
    @discardableResult func write(_ contents: [(PlatformPasteboardType, Data)]) -> Bool
    @discardableResult func write(fileURLs: [URL], images: [PlatformImage]) -> Bool
    func prepareWrite(fileURLs: [URL], images: [PlatformImage]) -> () -> Bool
}

public extension PlatformPasteboard {
    var hasRichText: Bool { availableType(from: [.rtf, .rtfd, .html]) != nil }
    var temporaryDropRoot: URL? { nil }
    func deferredPNG() -> (() -> Data?)? { nil }
    @discardableResult func clearContents() -> Int { declareTypes([]) }

    @discardableResult func setString(_ string: String, forType type: PlatformPasteboardType) -> Bool {
        setData(Data(string.utf8), forType: type)
    }

    func prepareWrite(fileURLs: [URL], images: [PlatformImage]) -> () -> Bool { { self.write(fileURLs: fileURLs, images: images) } }
    @discardableResult func writeFileURLs(_ urls: [URL]) -> Bool { write(fileURLs: urls, images: []) }
    @discardableResult func copyImage(_ image: PlatformImage) -> Bool { false }

    @discardableResult func write(_ contents: [(PlatformPasteboardType, Data)]) -> Bool {
        declareTypes(contents.map(\.0))
        return contents.filter { !setData($0.1, forType: $0.0) }.isEmpty
    }

    @discardableResult func copy(_ string: String) -> Bool { write([(.string, Data(string.utf8))]) }
}
