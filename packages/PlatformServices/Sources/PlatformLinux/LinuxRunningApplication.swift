import Foundation
import PlatformServices

public enum LinuxActivationTarget {
    case wayland(token: String)
    case x11(windowID: UInt32)
}

public protocol LinuxProcessShell: AnyObject {
    var currentPID: Int32 { get }
    var frontmostPID: Int32? { get }
    var applicationDirectories: [String] { get }
    var messagesLocale: String { get }
    func readFile(_ path: String) -> Data?
    func activationTarget(for pid: Int32) -> LinuxActivationTarget?
    func sendXdgActivationToken(_ token: String, to pid: Int32)
    func requestNetActiveWindow(_ windowID: UInt32)
}

public extension LinuxProcessShell {
    var currentPID: Int32 { ProcessInfo.processInfo.processIdentifier }

    var applicationDirectories: [String] {
        let env = ProcessInfo.processInfo.environment
        let home = env["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share"
        let dirs = env["XDG_DATA_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/share:/usr/share"
        return ([home] + dirs.components(separatedBy: ":")).filter { $0.hasPrefix("/") }.map { $0 + "/applications" }
    }

    var messagesLocale: String {
        let env = ProcessInfo.processInfo.environment
        return ["LC_ALL", "LC_MESSAGES", "LANG"].compactMap { env[$0] }.first { !$0.isEmpty } ?? ""
    }

    func readFile(_ path: String) -> Data? {
        try? Data(contentsOf: URL(fileURLWithPath: path))
    }
}

enum LinuxRunningApplication {
    static func make(pid: Int32, shell: LinuxProcessShell) -> PlatformRunningApplication? {
        guard let (process, live) = DesktopRunningApplication.process(pid, read: { LinuxProcessStatus($0, readFile: shell.readFile) }, startTime: \.startTime) else { return nil }
        let command = shell.readFile("/proc/\(pid)/cmdline").map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let executable = command?.split(separator: "/").last.map(String.init)
        let entry = desktopEntry(pid, executable, shell)
        let name = entry?.name ?? executable ?? process.name
        return DesktopRunningApplication(pid: pid, currentPID: { shell.currentPID }, live: { live() != nil },
                                         name: { name }, identifier: { entry?.id }, activation: {
            switch shell.activationTarget(for: pid) {
            case let .wayland(token)? where !token.isEmpty:
                return { shell.sendXdgActivationToken(token, to: pid) }
            case let .x11(windowID)? where windowID != 0:
                return { shell.requestNetActiveWindow(windowID) }
            default: return nil
            }
        })
    }

    private static func desktopEntry(_ pid: Int32, _ executable: String?, _ shell: LinuxProcessShell) -> (id: String, name: String?)? {
        let root = "/proc/\(pid)"
        if let data = shell.readFile(root + "/root/.flatpak-info"),
           let name = value(["name"], in: "Application", data: data), let id = identifier(name) {
            return (id, desktopName(id, shell))
        }
        if let data = shell.readFile(root + "/cgroup") {
            for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                for unit in line.split(separator: "/").reversed() {
                    if let entry = unitEntry(unit, shell) { return entry }
                }
            }
        }
        return executable.flatMap(identifier).map { ($0, desktopName($0, shell)) }
    }

    private static func unitEntry(_ unit: Substring, _ shell: LinuxProcessShell) -> (id: String, name: String?)? {
        guard unit.hasPrefix("app-") || unit.hasPrefix("snap."), let dot = unit.lastIndex(of: ".") else { return nil }
        let isScope = unit[dot...] == ".scope"
        guard isScope || unit[dot...] == ".service" else { return nil }
        if unit.hasPrefix("snap.") {
            var tag = unit[..<dot].dropFirst(5)
            if isScope {
                let suffix = tag.suffix(37)
                guard suffix.first == "-" || suffix.first == ".", UUID(uuidString: String(suffix.dropFirst())) != nil else { return nil }
                tag = tag.dropLast(suffix.count)
            }
            let fields = tag.split(separator: ".", omittingEmptySubsequences: false)
            guard fields.count == 2, fields.allSatisfy(isIDPart) else { return nil }
            let id = fields[0].replacingOccurrences(of: "_", with: "+") + "_" + String(fields[1])
            return (id, desktopName(id, shell))
        }
        let name = unit[..<dot].dropFirst(4)
        let parts = (isScope ? name : name.prefix { $0 != "@" }).split(separator: "-", omittingEmptySubsequences: false)
        let fields = isScope ? parts.dropLast() : parts[...]
        guard (1...2).contains(fields.count), parts.allSatisfy({ !$0.isEmpty }), let rawID = fields.last else { return nil }
        let id = rawID.replacingOccurrences(of: "\\x2d", with: "-")
        if identifier(id) != nil { return (id, desktopName(id, shell)) }
        guard isIDPart(id[...]), let name = desktopName(id, shell) else { return nil }
        return (id, name)
    }

    private static func isIDPart(_ part: Substring) -> Bool {
        !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private static func identifier(_ id: String) -> String? {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.allSatisfy({ isIDPart($0) && $0.first?.isNumber == false }) else { return nil }
        return id
    }

    private static func desktopName(_ id: String, _ shell: LinuxProcessShell) -> String? {
        let locale = shell.messagesLocale.split(separator: "@", maxSplits: 1)
        let country = locale.first?.prefix { $0 != "." } ?? "", modifier = locale.count > 1 ? "@" + locale[1].prefix { $0 != "." } : ""
        let keys = [country, country.prefix { $0 != "_" }].flatMap { ["Name[\($0)\(modifier)]", "Name[\($0)]"] } + ["Name"]
        for directory in shell.applicationDirectories {
            if let data = shell.readFile(directory + "/" + id + ".desktop") {
                return value(keys, in: "Desktop Entry", data: data)
            }
        }
        return nil
    }

    private static func value(_ keys: [String], in group: String, data: Data) -> String? {
        var selected = false, found: String?, keys = keys[...]
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("[") { selected = text == "[\(group)]" }
            if selected, let separator = text.firstIndex(of: "="), let rank = keys.firstIndex(of: text[..<separator].trimmingCharacters(in: .whitespaces)) {
                let value = text[text.index(after: separator)...].trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { (found, keys) = (value, keys[..<rank]) }
            }
        }
        return found
    }
}
