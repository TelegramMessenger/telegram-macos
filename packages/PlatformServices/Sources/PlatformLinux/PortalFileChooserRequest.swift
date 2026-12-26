import Foundation
import PlatformServices

public protocol PortalParentWindow: AnyObject {
    var portalIdentifier: String { get }
    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation
}

public struct PortalFileFilter: Equatable {
    public enum Rule: Equatable {
        case glob(String)
        case mimeType(String)
    }

    public let name: String
    public let rules: [Rule]

    public init(name: String, rules: [Rule]) {
        self.name = name
        self.rules = rules
    }
}

public enum PortalOption: Equatable {
    case string(String)
    case flag(Bool)
    case path([UInt8])
    case filters([PortalFileFilter])
}

public struct PortalFileChooserRequest: Equatable {
    public enum Method: String {
        case open = "OpenFile"
        case save = "SaveFile"
    }

    public let method: Method
    public let parent: String
    public let title: String
    public let options: [String: PortalOption]

    public init(open request: PlatformOpenPanelRequest, host: PlatformPanelHost, token: String) {
        let directory = request.canChooseDirectories && !request.canChooseFiles
        var options = Self.options(host: host, token: token, folder: request.directoryURL, prompt: request.prompt)
        options["multiple"] = .flag(request.allowsMultipleSelection)
        options["directory"] = .flag(directory)
        if !directory, let filter = Self.filter(extensions: Self.literalExtensions(request.allowedFileExtensions), contentTypes: request.allowedContentTypeIdentifiers) {
            options["filters"] = .filters([filter])
        }
        self.init(method: .open, host: host, title: request.message, options: options)
    }

    public init(save request: PlatformSavePanelRequest, host: PlatformPanelHost, token: String) {
        let request = request.withoutBidiControls
        var options = Self.options(host: host, token: token, folder: request.directoryURL, prompt: request.prompt)
        let extensions = Self.literalExtensions(request.allowedFileExtensions)
        if let candidate = Self.fileName(request.nameFieldStringValue, extensions: extensions),
           let name = PlatformSavePanelRequest.ComponentLimit.linux.suggestion(candidate, extensions: extensions?.map(\.suffix) ?? []) {
            options["current_name"] = .string(name)
        }
        options["filters"] = Self.filter(extensions: extensions, contentTypes: nil).map { .filters([$0]) }
        self.init(method: .save, host: host, title: request.message, options: options)
    }

    private init(method: Method, host: PlatformPanelHost, title: String?, options: [String: PortalOption]) {
        self.method = method
        if case let .sheet(window) = host, let window = window as? PortalParentWindow {
            parent = window.portalIdentifier
        } else {
            parent = ""
        }
        self.title = title?.contains("\0") == true ? "" : title ?? ""
        self.options = options
    }

    static func makeToken() -> String {
        "tg" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    public static func handlePath(sender: String, token: String) -> String {
        let name = sender.drop { $0 == ":" }.replacingOccurrences(of: ".", with: "_")
        return "/org/freedesktop/portal/desktop/request/\(name)/\(token)"
    }

    private static func options(host: PlatformPanelHost, token: String, folder: URL?, prompt: String?) -> [String: PortalOption] {
        var options: [String: PortalOption] = ["handle_token": .string(token)]
        switch host {
        case .floating, .above: options["modal"] = .flag(false)
        case .sheet, .modal: options["modal"] = .flag(true)
        }
        if let folder = folder, folder.isFileURL, ["", "localhost"].contains(folder.host?.lowercased() ?? ""),
           folder.user == nil, folder.password == nil, folder.port == nil, folder.query == nil, folder.fragment == nil,
           folder.path.hasPrefix("/"), !folder.absoluteString.contains("%00") {
            options["current_folder"] = .path(Array(folder.path.utf8) + [0])
        }
        if let prompt = prompt, !prompt.contains("\0") {
            options["accept_label"] = .string(prompt.replacingOccurrences(of: "_", with: "__"))
        }
        return options
    }

    private typealias LiteralExtension = (suffix: String, glob: String)

    private static func literalExtensions(_ extensions: [String]?) -> [LiteralExtension]? {
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\*?[]"))
        var seen = Set<Data>()
        return extensions?.compactMap { item in
            let suffix = String(item.drop(while: { $0 == "." }))
            guard !suffix.isEmpty, suffix.rangeOfCharacter(from: invalid) == nil, !suffix.unicodeScalars.contains(where: PlatformDownloadName.isBidiControl) else { return nil }
            let glob = "*." + anyCase(suffix)
            guard seen.insert(Data(glob.utf8)).inserted else { return nil }
            return (suffix, glob)
        }
    }

    private static let mimeTypes = ["public.image": "image/*", "public.movie": "video/*", "public.audio": "audio/*"]

    static func globs(for rule: PortalFileFilter.Rule) -> [String] {
        switch rule {
        case let .glob(pattern): return [pattern]
        case let .mimeType(type):
            guard let identifier = mimeTypes.first(where: { $0.value == type })?.key else { return [] }
            return mediaFileExtensions(for: identifier).map { "*." + anyCase($0) }
        }
    }

    private static func filter(extensions: [LiteralExtension]?, contentTypes: [String]?) -> PortalFileFilter? {
        if let extensions = extensions {
            guard !extensions.isEmpty else { return nil }
            let name = extensions.map { "*." + $0.suffix }.joined(separator: ", ")
            return PortalFileFilter(name: name, rules: extensions.map { .glob($0.glob) })
        }
        guard let contentTypes = contentTypes, !contentTypes.isEmpty else { return nil }
        let types = contentTypes.compactMap { mimeTypes[$0] }
        guard types.count == contentTypes.count else { return nil }
        return PortalFileFilter(name: types.joined(separator: ", "), rules: types.map { .mimeType($0) })
    }

    private static func anyCase(_ text: String) -> String {
        text.map { character in
            guard character.isASCII, character.isLetter else { return String(character) }
            return "[" + character.lowercased() + character.uppercased() + "]"
        }.joined()
    }

    private static func fileName(_ name: String, extensions: [LiteralExtension]?) -> String? {
        guard !name.isEmpty, name != ".", name != ".." else { return nil }
        let name = name.replacingOccurrences(of: "/", with: "_", options: .literal).replacingOccurrences(of: "\0", with: "_")
        guard let extensions = extensions, let first = extensions.first?.suffix else { return name }
        let matches = extensions.contains { item in
            let ending = name.unicodeScalars.suffix(item.suffix.unicodeScalars.count + 1)
            return ("*" + anyCase(String(ending))).utf8.elementsEqual(item.glob.utf8)
        }
        return matches ? name : name + "." + first
    }
}
