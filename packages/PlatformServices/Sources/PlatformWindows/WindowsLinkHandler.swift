import Foundation

public protocol WindowsRegistryDriver: AnyObject {
    var hasPackageIdentity: Bool { get }
    func string(_ name: String, inUserKey key: String) -> String?
    func setString(_ value: String, for name: String, inUserKey key: String) -> Bool
    func associationsDidChange()
}

public struct WindowsLinkHandler {
    private typealias Entry = (key: String, name: String, value: String)

    private let program: String?
    private let registry: WindowsRegistryDriver

    public init(executable: String, registry: WindowsRegistryDriver) {
        let path = WindowsFilePath.normalizeReturnedPath(executable.replacingOccurrences(of: "/", with: "\\", options: .literal))
        program = path.flatMap { $0.unicodeScalars.contains("\"") ? nil : $0 }
        self.registry = registry
    }

    func register(scheme: String) {
        guard let program, !registry.hasPackageIdentity else { return }
        let id = "org.telegram.LinkHandler", progID = id + "." + scheme
        let capabilities = "Software\\\(id)\\Capabilities"
        let command = "\"\(program)\" -- \"%1\""
        func classKey(_ name: String) -> String { "Software\\Classes\\" + name }
        func commandKey(_ name: String) -> String { classKey(name) + "\\shell\\open\\command" }
        func description(_ name: String) -> [Entry] {
            [(classKey(name), "", "URL:Telegram Link"), (classKey(name) + "\\DefaultIcon", "", program + ",0")]
        }
        let registered = registry.string("", inUserKey: commandKey(progID))
        let current = registry.string("", inUserKey: commandKey(scheme))
        var entries: [Entry] = [
            (capabilities, "ApplicationName", "Telegram"),
            (capabilities, "ApplicationDescription", "Telegram"),
            (capabilities + "\\UrlAssociations", scheme, progID),
            ("Software\\RegisteredApplications", "Telegram", capabilities),
        ]
        entries += description(progID)
        if current == nil || current == registered || registered == nil && !hasUserChoice(scheme) {
            entries.append((classKey(scheme), "URL Protocol", ""))
            entries += description(scheme)
            entries.append((commandKey(scheme), "", command))
        }
        entries.append((commandKey(progID), "", command))
        write(entries)
    }

    private func hasUserChoice(_ scheme: String) -> Bool {
        let key = "Software\\Microsoft\\Windows\\Shell\\Associations\\UrlAssociations\\\(scheme)\\UserChoice"
        return [key, key + "Latest\\ProgId"].contains { registry.string("ProgId", inUserKey: $0)?.isEmpty == false }
    }

    private func write(_ entries: [Entry]) {
        var changed = false
        for (key, name, value) in entries where registry.string(name, inUserKey: key) != value {
            guard registry.setString(value, for: name, inUserKey: key) else { break }
            changed = true
        }
        if changed { registry.associationsDidChange() }
    }
}
