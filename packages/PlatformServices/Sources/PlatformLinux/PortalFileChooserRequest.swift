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
        let filter = DesktopFileRules.linux.filter(for: request)
        var options = Self.options(host: host, token: token, folder: request.directoryURL, prompt: request.prompt, filter: filter)
        options["multiple"] = .flag(request.allowsMultipleSelection)
        options["directory"] = .flag(request.choosesOnlyFolders)
        self.init(method: .open, host: host, title: request.message, options: options)
    }

    public init(save request: PlatformSavePanelRequest, host: PlatformPanelHost, token: String) {
        let rules = DesktopFileRules.linux, filter = rules.filter(request.allowedFileExtensions)
        var options = Self.options(host: host, token: token, folder: request.directoryURL, prompt: request.prompt, filter: filter)
        options["current_name"] = rules.suggestedName(for: request).map(PortalOption.string)
        self.init(method: .save, host: host, title: request.message, options: options)
    }

    private init(method: Method, host: PlatformPanelHost, title: String?, options: [String: PortalOption]) {
        self.method = method
        if case let .sheet(window) = host, let window = window as? PortalParentWindow {
            parent = window.portalIdentifier
        } else {
            parent = ""
        }
        self.title = DesktopFileRules.label(title) ?? ""
        self.options = options
    }

    static func makeToken() -> String {
        "tg" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    public static func handlePath(sender: String, token: String) -> String {
        let name = sender.drop { $0 == ":" }.replacingOccurrences(of: ".", with: "_")
        return "/org/freedesktop/portal/desktop/request/\(name)/\(token)"
    }

    private static func options(host: PlatformPanelHost, token: String, folder: URL?, prompt: String?, filter: DesktopFileFilter?) -> [String: PortalOption] {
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
        options["accept_label"] = DesktopFileRules.label(prompt).map { .string($0.replacingOccurrences(of: "_", with: "__")) }
        options["filters"] = filter.map { filter in
            let rules: [PortalFileFilter.Rule] = filter.mimeTypes.isEmpty ? filter.extensions.map { .glob(glob($0)) } : filter.mimeTypes.map { .mimeType($0) }
            return .filters([PortalFileFilter(name: filter.name, rules: rules)])
        }
        return options
    }

    static func globs(for rule: PortalFileFilter.Rule) -> [String] {
        switch rule {
        case let .glob(pattern): return [pattern]
        case let .mimeType(type):
            return DesktopFileRules.media.first { $0.mimeType == type }.map { mediaFileExtensions(for: $0.type).map(glob) } ?? []
        }
    }

    private static func glob(_ suffix: String) -> String {
        "*." + suffix.map { character in
            guard character.isASCII, character.isLetter else { return String(character) }
            return "[" + character.lowercased() + character.uppercased() + "]"
        }.joined()
    }
}
