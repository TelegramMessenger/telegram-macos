import Foundation

public enum PlatformPanelHost {
    case sheet(window: AnyObject)
    case floating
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
    public var appearanceName: String?

    public init(canChooseFiles: Bool = true, canChooseDirectories: Bool = false, canCreateDirectories: Bool? = nil, allowsMultipleSelection: Bool = false,
                allowedFileExtensions: [String]? = nil, allowedContentTypeIdentifiers: [String]? = nil, directoryURL: URL? = nil,
                message: String? = nil, prompt: String? = nil, appearanceName: String? = nil) {
        (self.canChooseFiles, self.canChooseDirectories) = (canChooseFiles, canChooseDirectories)
        (self.canCreateDirectories, self.allowsMultipleSelection) = (canCreateDirectories, allowsMultipleSelection)
        (self.allowedFileExtensions, self.allowedContentTypeIdentifiers) = (allowedFileExtensions, allowedContentTypeIdentifiers)
        (self.directoryURL, self.message, self.prompt, self.appearanceName) = (directoryURL, message, prompt, appearanceName)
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

public protocol PlatformPanel: AnyObject {
    func cancel()
}

public protocol PlatformFilePanels: AnyObject {
    @discardableResult func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                                 completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel
    @discardableResult func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                                 completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel
}

public extension PlatformFilePanels {
    @discardableResult func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost,
                                 completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        return open(request, host: host, willPresent: nil, completion: completion)
    }

    @discardableResult func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost,
                                 completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        return save(request, host: host, willPresent: nil, completion: completion)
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
    func showPicker(items: [PlatformShareItem], relativeTo rectInWindow: CGRect, in window: AnyObject, preferredEdge: PlatformRectEdge,
                    completion: ((Bool) -> Void)?)
}
