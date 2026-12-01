import Foundation
import Localization
import Security

public struct DictatorRelease: Equatable {
    public let build: Int
    public let version: String
    public let internalUrl: String?
    public let minimumSystemVersion: String?
    public let length: Int64

    public init(build: Int, version: String, internalUrl: String?, minimumSystemVersion: String?, length: Int64 = 0) {
        self.build = build
        self.version = version
        self.internalUrl = internalUrl
        self.minimumSystemVersion = minimumSystemVersion
        self.length = length
    }

    public var title: String {
        return "\(version) (\(build))"
    }
}

public enum DictatorInstallError: Error, Equatable {
    case unpacked
    case noApp
    case wrongApp
    case unsigned(String)
    case moved(String)

    public var text: String {
        switch self {
        case .unpacked:
            return strings().dictatorInstallDownloadCouldNotBeUnpacked
        case .noApp:
            return strings().dictatorInstallDownloadHasNoAppInside
        case .wrongApp:
            return strings().dictatorInstallDownloadIsNotTheDictatorBuildThatWas
        case let .unsigned(reason):
            return strings().dictatorInstallDownloadIsNotSignedByTelegram(reason)
        case let .moved(reason):
            return strings().dictatorInstallDictatorCouldNotBePutInApplications(reason)
        }
    }
}

public enum DictatorInstall {
    public static let bundleIdentifier = "org.telegram.agent-harness"
    public static let teamIdentifier = "6N38VWS5BX"

    public static func parse(_ data: Data) -> [DictatorRelease] {
        let reader = DictatorAppcastReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else {
            return []
        }
        return reader.items
    }

    public static func newest(_ releases: [DictatorRelease], system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> DictatorRelease? {
        return releases.filter { $0.internalUrl?.isEmpty == false && supports(system, minimum: $0.minimumSystemVersion) }.max { $0.build < $1.build }
    }

    static func supports(_ system: OperatingSystemVersion, minimum: String?) -> Bool {
        guard let minimum, !minimum.isEmpty else {
            return true
        }
        let parts = minimum.split(separator: ".").map { Int($0) ?? 0 }
        let needed = [parts.first ?? 0, parts.count > 1 ? parts[1] : 0, parts.count > 2 ? parts[2] : 0]
        let have = [system.majorVersion, system.minorVersion, system.patchVersion]
        for (lhs, rhs) in zip(have, needed) where lhs != rhs {
            return lhs > rhs
        }
        return true
    }

    public static func counts(_ app: URL, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        let components = app.standardizedFileURL.pathComponents
        return !components.contains(".Trash") && !components.contains("AppTranslocation") && exists(app.path)
    }

    public static func destination(home: URL = FileManager.default.homeDirectoryForCurrentUser, writable: (String) -> Bool = { FileManager.default.isWritableFile(atPath: $0) }) -> URL {
        let system = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if writable(system.path) {
            return system
        }
        return home.appendingPathComponent("Applications", isDirectory: true)
    }

    public static func verifyCode(_ app: URL) -> Result<Void, DictatorInstallError> {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            return .failure(.unsigned("no signature"))
        }
        var requirement: SecRequirement?
        let text = "anchor apple generic and identifier \"\(bundleIdentifier)\" and certificate leaf[subject.OU] = \"\(teamIdentifier)\""
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            return .failure(.unsigned("no requirement"))
        }
        let status = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate), requirement)
        guard status == errSecSuccess else {
            return .failure(.unsigned("\(status)"))
        }
        return .success(())
    }

    public static let quarantine = "com.apple.quarantine"

    public static func unquarantine(_ app: URL) {
        var paths = [app.path]
        if let walk = FileManager.default.enumerator(atPath: app.path) {
            while let next = walk.nextObject() as? String {
                paths.append(app.appendingPathComponent(next).path)
            }
        }
        paths.forEach { removexattr($0, quarantine, XATTR_NOFOLLOW) }
    }

    public static func isQuarantined(_ path: String) -> Bool {
        return getxattr(path, quarantine, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    public static func runs(_ bundleURL: URL?, from app: URL) -> Bool {
        guard let bundleURL else {
            return false
        }
        return bundleURL.path.contains("/AppTranslocation/") || bundleURL.standardizedFileURL.resolvingSymlinksInPath().path == app.standardizedFileURL.resolvingSymlinksInPath().path
    }

    public static let unzipTimeout: Double = 180

    public static func unzip(_ archive: URL, into folder: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, folder.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return false
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + unzipTimeout) {
            if process.isRunning {
                process.terminate()
            }
        }
        process.waitUntilExit()
        return process.terminationReason == .exit && process.terminationStatus == 0
    }

    public static func install(archive: URL, release: DictatorRelease, into folder: URL, name: String? = nil, unzip: (URL, URL) -> Bool = DictatorInstall.unzip, verify: (URL) -> Result<Void, DictatorInstallError> = DictatorInstall.verifyCode) -> Result<URL, DictatorInstallError> {
        let manager = FileManager.default
        let work = manager.temporaryDirectory.appendingPathComponent("dictator-install-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: work) }
        do {
            try manager.createDirectory(at: work, withIntermediateDirectories: true)
        } catch {
            return .failure(.unpacked)
        }
        guard unzip(archive, work) else {
            return .failure(.unpacked)
        }
        let apps = ((try? manager.contentsOfDirectory(at: work, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey])) ?? []).filter { url in
            let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            return url.pathExtension == "app" && values?.isSymbolicLink == false && values?.isDirectory == true
        }
        guard apps.count == 1, let app = apps.first else {
            return .failure(.noApp)
        }
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
        guard info["CFBundleIdentifier"] as? String == bundleIdentifier, (info["CFBundleVersion"] as? String).flatMap({ Int($0) }) == release.build else {
            return .failure(.wrongApp)
        }
        if case let .failure(error) = verify(app) {
            return .failure(error)
        }
        unquarantine(app)
        let target = folder.appendingPathComponent(name ?? app.lastPathComponent, isDirectory: true)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            if manager.fileExists(atPath: target.path) || (try? target.checkResourceIsReachable()) == true || (try? manager.destinationOfSymbolicLink(atPath: target.path)) != nil {
                let existing = NSDictionary(contentsOf: target.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
                let link = (try? target.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
                guard !link, existing?["CFBundleIdentifier"] as? String == bundleIdentifier else {
                    return .failure(.moved(strings().dictatorInstallAnotherAppNamedIsAlreadyThere(target.lastPathComponent)))
                }
                _ = try manager.replaceItemAt(target, withItemAt: app)
            } else {
                try manager.moveItem(at: app, to: target)
            }
        } catch {
            return .failure(.moved(error.localizedDescription))
        }
        return .success(target)
    }
}

private final class DictatorAppcastReader: NSObject, XMLParserDelegate {
    var items: [DictatorRelease] = []
    private var inItem = false
    private var text = ""
    private var minimum: String?
    private var enclosure: [String: String]?

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        text = ""
        switch elementName {
        case "item":
            inItem = true
            minimum = nil
            enclosure = nil
        case "enclosure" where inItem:
            enclosure = attributeDict
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inItem else {
            return
        }
        switch elementName {
        case "sparkle:minimumSystemVersion", "minimumSystemVersion":
            minimum = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "item":
            inItem = false
            if let enclosure, enclosure["forbidden"] != "true", let build = enclosure["sparkle:version"].flatMap({ Int($0) }) {
                items.append(DictatorRelease(build: build, version: enclosure["sparkle:shortVersionString"] ?? String(build), internalUrl: enclosure["internalUrl"], minimumSystemVersion: minimum, length: Int64(enclosure["length"] ?? "") ?? 0))
            }
        default:
            break
        }
        text = ""
    }
}
