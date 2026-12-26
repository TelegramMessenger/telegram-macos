import Dispatch
import Foundation

public enum PlatformPanelHost {
    case sheet(window: AnyObject)
    case floating
    case above(window: AnyObject)
    case modal
}

public struct PlatformOpenPanelRequest {
    public var canChooseFiles: Bool
    public var canChooseDirectories: Bool
    public var canCreateDirectories: Bool?
    public var allowsMultipleSelection: Bool
    public var allowedFileExtensions: [String]?
    public var allowedContentTypeIdentifiers: [String]?
    public var directoryURL: URL?
    public var message: String?
    public var prompt: String?
    public var appearance: PlatformAppearance?

    public init(canChooseFiles: Bool = true, canChooseDirectories: Bool = false, canCreateDirectories: Bool? = nil, allowsMultipleSelection: Bool = false,
                allowedFileExtensions: [String]? = nil, allowedContentTypeIdentifiers: [String]? = nil, directoryURL: URL? = nil,
                message: String? = nil, prompt: String? = nil, appearance: PlatformAppearance? = nil) {
        (self.canChooseFiles, self.canChooseDirectories) = (canChooseFiles, canChooseDirectories)
        (self.canCreateDirectories, self.allowsMultipleSelection) = (canCreateDirectories, allowsMultipleSelection)
        (self.allowedFileExtensions, self.allowedContentTypeIdentifiers) = (allowedFileExtensions, allowedContentTypeIdentifiers)
        (self.directoryURL, self.message, self.prompt, self.appearance) = (directoryURL, message, prompt, appearance)
    }
}

public struct PlatformSavePanelRequest {
    public var nameFieldStringValue: String
    public var canCreateDirectories: Bool?
    public var allowedFileExtensions: [String]?
    public var directoryURL: URL?
    public var message: String?
    public var prompt: String?
    public var appearanceName: String?

    public init(nameFieldStringValue: String = "", canCreateDirectories: Bool? = nil, allowedFileExtensions: [String]? = nil, directoryURL: URL? = nil,
                message: String? = nil, prompt: String? = nil, appearanceName: String? = nil, fallbackFileExtension: String? = nil) {
        self.nameFieldStringValue = nameFieldStringValue
        if let ext = fallbackFileExtension, !ext.isEmpty, !nameFieldStringValue.isEmpty,
           nameFieldStringValue.pathWithSingleSlashes.pathExtension.isEmpty,
           let suggested = nameFieldStringValue.pathWithSingleSlashes.appendingPathExtension(ext) {
            self.nameFieldStringValue = suggested
        }
        (self.allowedFileExtensions, self.canCreateDirectories) = (allowedFileExtensions, canCreateDirectories)
        (self.directoryURL, self.message, self.prompt, self.appearanceName) = (directoryURL, message, prompt, appearanceName)
    }

    public var withoutBidiControls: Self {
        var request = self
        request.nameFieldStringValue = String(String.UnicodeScalarView(nameFieldStringValue.unicodeScalars.map { $0.properties.isBidiControl ? "_" : $0 }))
        return request
    }
}

public extension PlatformSavePanelRequest {
    enum ComponentLimit {
        case linux, windows

        private func units(_ text: String) -> Int {
            switch self {
            case .linux: return text.utf8.count
            case .windows: return text.utf16.count
            }
        }

        public func suggestion(_ name: String, extensions: [String]) -> String? {
            guard units(name) > 255 else { return name }
            let matched = extensions.compactMap {
                name.range(of: "." + $0, options: [.caseInsensitive, .backwards, .anchored])?.lowerBound
            }.min()
            let split: String.Index
            if let matched {
                split = matched
            } else if let dot = name.unicodeScalars.lastIndex(of: "."), dot != name.startIndex, name.unicodeScalars.index(after: dot) != name.endIndex {
                split = dot
            } else {
                split = name.endIndex
            }
            let suffix = String(name[split...])
            var remaining = 255 - units(suffix)
            var stem = ""
            for character in name[..<split] {
                remaining -= units(String(character))
                guard remaining >= 0 else { break }
                stem.append(character)
            }
            guard !stem.isEmpty else { return nil }
            let result = stem + suffix
            return result == "." || result == ".." ? nil : result
        }
    }
}

public enum PlatformPanelResult<Value> {
    case chosen(Value)
    case cancelled
    case failed
}

public extension PlatformPanelResult {
    var value: Value? {
        if case let .chosen(value) = self {
            return value
        }
        return nil
    }
}

package extension PlatformPanelResult where Value == [URL] {
    static func validatedFiles(_ entries: [String], allowsMultiple: Bool, decode: (String) -> URL?) -> Self {
        let urls = entries.compactMap(decode)
        guard !urls.isEmpty, urls.count == entries.count, urls.count == 1 || allowsMultiple else { return .failed }
        return .chosen(urls)
    }

    var singleFile: PlatformPanelResult<URL> {
        switch self {
        case let .chosen(urls): return urls.count == 1 ? .chosen(urls[0]) : .failed
        case .cancelled: return .cancelled
        case .failed: return .failed
        }
    }
}

public protocol PlatformPanel: AnyObject {
    func cancel()
}

public protocol PlatformPhoto: AnyObject {
    func copy(into directory: URL, completion: @escaping (URL?) -> Void) -> Progress?
}

public final class PlatformFilePhoto: PlatformPhoto {
    public typealias Load = (String, @escaping (URL?) -> Void) -> Progress?
    private let types: [String]
    private let load: Load

    public init(typeIdentifiers: [String], load: @escaping Load) {
        self.types = typeIdentifiers
        self.load = load
    }

    public func copy(into directory: URL, completion: @escaping (URL?) -> Void) -> Progress? {
        let app = Platform.current.application
        let image = types.first { app.typeIdentifier($0, conformsTo: "public.image") }
        let movie = types.first { app.typeIdentifier($0, conformsTo: "public.movie") }
        let live = types.contains { $0.caseInsensitiveCompare("com.apple.live-photo") == .orderedSame }
        guard let type = live ? image ?? movie : movie ?? image else { completion(nil); return nil }
        return load(type) { url in
            completion(url.flatMap { source in
                let ext = source.pathExtension
                let matches = app.typeIdentifier(forFileExtension: ext).map { app.typeIdentifier($0, conformsTo: type) } == true
                let suffix = matches ? ext : app.preferredFilenameExtension(forTypeIdentifier: type) ?? (type == movie ? "mov" : "jpg")
                let destination = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
                do {
                    try FileManager.default.copyItem(at: source, to: destination)
                    return destination
                } catch {
                    try? FileManager.default.removeItem(at: destination)
                    return nil
                }
            })
        }
    }
}

public protocol PlatformFilePanels: AnyObject {
    func mimeType(forExtension ext: String) -> String?
    func filenameExtension(forMIMEType type: String) -> String?
    func choosePhotos(limit: Int, in window: AnyObject, completion: @escaping ([PlatformPhoto]) -> Void) -> PlatformPanel?
    @discardableResult func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                                 completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel
    @discardableResult func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                                 completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel
}

public extension PlatformFilePanels {
    func mimeType(forExtension ext: String) -> String? { nil }
    func filenameExtension(forMIMEType type: String) -> String? { nil }
    func choosePhotos(limit: Int, in window: AnyObject, completion: @escaping ([PlatformPhoto]) -> Void) -> PlatformPanel? {
        completion([])
        return nil
    }

    @discardableResult func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost,
                                 completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        return open(request, host: host, willPresent: nil, completion: completion)
    }

    @discardableResult func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost,
                                 completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        return save(request, host: host, willPresent: nil, completion: completion)
    }
}

public protocol OpenPanelPhotoPicker: PlatformFilePanels {}

public extension OpenPanelPhotoPicker {
    func choosePhotos(limit: Int, in window: AnyObject, completion: @escaping ([PlatformPhoto]) -> Void) -> PlatformPanel? {
        let request = PlatformOpenPanelRequest(allowsMultipleSelection: limit != 1, allowedContentTypeIdentifiers: ["public.image", "public.movie"])
        return open(request, host: .sheet(window: window)) { result in
            guard case let .chosen(urls) = result else { return completion([]) }
            let app = Platform.current.application
            var photos: [PlatformPhoto] = []
            for url in urls {
                let type = app.typeIdentifier(forFileExtension: url.pathExtension)
                photos.append(PlatformFilePhoto(typeIdentifiers: type.map { [$0] } ?? []) { _, receive in
                    DispatchQueue.global(qos: .userInitiated).async {
                        let source = url.followingLinks
                        let attributes = try? FileManager.default.attributesOfItem(atPath: source.path)
                        receive(attributes?[.type] as? FileAttributeType == .typeRegular ? source : nil)
                    }
                    return nil
                })
                if photos.count == limit { break }
            }
            completion(photos)
        }
    }
}

public enum PlatformRectEdge: Hashable {
    case minX
    case minY
    case maxX
    case maxY
}

public enum PlatformShareItem {
    case text(String)
    case url(URL)
    case file(URL)
}

public protocol PlatformSharing: AnyObject {
    var isAvailable: Bool { get }
    func showPicker(items: [PlatformShareItem], relativeTo rectInWindow: CGRect, in window: AnyObject, preferredEdge: PlatformRectEdge,
                    completion: ((Bool) -> Void)?)
}

public extension PlatformSharing {
    var isAvailable: Bool { true }
}
