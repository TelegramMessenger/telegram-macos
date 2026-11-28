import Foundation
import UniformTypeIdentifiers

public final class MacFileGate {
    public static let sizeLimit = 40 * 1024 * 1024
    public static let memory: TimeInterval = 6 * 3600
    public static let blockedFolders = ["Library", ".ssh", ".gnupg", ".aws", ".config", ".kube", ".docker", ".netrc", ".git-credentials", ".password-store", ".local/share/keyrings", "Keychains"]

    private let lock = NSLock()
    private let home: String
    private let now: () -> Date
    private var seen: [String: Date] = [:]

    public init(home: String = NSHomeDirectory(), now: @escaping () -> Date = Date.init) {
        self.home = (home as NSString).standardizingPath
        self.now = now
    }

    public func remember(_ text: String) {
        let paths = MacFileGate.paths(in: text, home: home).filter { !MacFileGate.tooBroad($0, home: home) }
        guard !paths.isEmpty else { return }
        lock.lock()
        let date = now()
        for path in paths {
            seen[path] = date
        }
        seen = seen.filter { date.timeIntervalSince($0.value) < MacFileGate.memory }
        lock.unlock()
    }

    public func wasMentioned(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let normalized = MacFileGate.normalize(path, home: home)
        return seen.contains { key, date in
            now().timeIntervalSince(date) < MacFileGate.memory && (normalized == key || normalized.hasPrefix(key.hasSuffix("/") ? key : key + "/"))
        }
    }

    static func tooBroad(_ path: String, home: String) -> Bool {
        if ["/", home, "/Users", "/tmp", "/private/tmp", "/Volumes"].contains(path) {
            return true
        }
        for root in ["/Users/", "/Volumes/"] where path.hasPrefix(root) {
            if !path.dropFirst(root.count).contains("/") {
                return true
            }
        }
        return false
    }

    static func normalize(_ path: String, home: String) -> String {
        var value = path.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\"'`()[]{}<>,;"))
        if value.hasPrefix("~/") {
            value = home + String(value.dropFirst())
        }
        return (value as NSString).standardizingPath
    }

    static func paths(in text: String, home: String) -> [String] {
        guard let pattern = try? NSRegularExpression(pattern: "(?:~|" + NSRegularExpression.escapedPattern(for: home) + #"|/Users|/tmp|/private/tmp|/Volumes)/[^\s"'`<>|,;:)\]}]+"#) else {
            return []
        }
        let unescaped = text.replacingOccurrences(of: "\\/", with: "/")
        let range = NSRange(unescaped.startIndex..., in: unescaped)
        return pattern.matches(in: unescaped, range: range).compactMap { match in
            Range(match.range, in: unescaped).map { normalize(String(unescaped[$0]).trimmingCharacters(in: CharacterSet(charactersIn: ".")), home: home) }
        }
    }

    public func check(_ path: String) -> Result<URL, HarnessFailure> {
        let normalized = MacFileGate.normalize(path, home: home)
        guard normalized.hasPrefix("/") else {
            return .failure(HarnessFailure("give the full Mac path, e.g. /Users/you/Desktop/file.png"))
        }
        let resolved = URL(fileURLWithPath: normalized).resolvingSymlinksInPath().path
        let allowedRoots = [home, "/tmp", "/private/tmp", "/Volumes"]
        guard allowedRoots.contains(where: { resolved == $0 || resolved.hasPrefix($0 + "/") }) else {
            return .failure(HarnessFailure("only files in the user's home folder, /tmp or external drives can be fetched"))
        }
        if resolved.hasPrefix(home + "/") {
            let relative = String(resolved.dropFirst(home.count + 1))
            if let blocked = MacFileGate.blockedFolders.first(where: { relative == $0 || relative.hasPrefix($0 + "/") }) {
                return .failure(HarnessFailure("~/\(blocked) holds private settings and keys; it can't be fetched"))
            }
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return .failure(HarnessFailure("no file at \(normalized) on the Mac"))
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: resolved)[.size] as? NSNumber)?.intValue ?? 0
        guard size <= MacFileGate.sizeLimit else {
            return .failure(HarnessFailure("files are at most 40 MB"))
        }
        return .success(URL(fileURLWithPath: resolved))
    }

    public static func mimeType(_ url: URL) -> String {
        return UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }
}
