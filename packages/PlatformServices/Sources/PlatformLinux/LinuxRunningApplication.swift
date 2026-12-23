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
    func readFile(_ path: String) -> Data?
    func activationTarget(for pid: Int32) -> LinuxActivationTarget?
    func sendXdgActivationToken(_ token: String, to pid: Int32)
    func requestNetActiveWindow(_ windowID: UInt32)
}

public extension LinuxProcessShell {
    var currentPID: Int32 { ProcessInfo.processInfo.processIdentifier }

    var applicationDirectories: [String] {
        LinuxRunningApplication.applicationDirectories(environment: ProcessInfo.processInfo.environment, homeDirectory: NSHomeDirectory())
    }

    func readFile(_ path: String) -> Data? {
        try? Data(contentsOf: URL(fileURLWithPath: path))
    }
}

final class LinuxRunningApplication: PlatformRunningApplication {
    private let pid: Int32
    private let shell: LinuxProcessShell
    private let startTime: UInt64
    let localizedName: String?
    let bundleIdentifier: String?

    init?(pid: Int32, shell: LinuxProcessShell) {
        guard pid > 0, let process = Self.process(pid, shell) else { return nil }
        self.pid = pid
        self.shell = shell
        startTime = process.startTime
        let command = shell.readFile("/proc/\(pid)/cmdline").map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let executable = command?.split(separator: "/").last.map(String.init)
        let id = Self.desktopID(pid, executable, shell)
        bundleIdentifier = id
        localizedName = id.flatMap { Self.desktopName($0, shell) } ?? executable ?? process.name
    }

    var isCurrent: Bool { pid == shell.currentPID }
    var isTerminated: Bool { Self.process(pid, shell)?.startTime != startTime }
    var canActivate: Bool { target != nil }

    private var target: LinuxActivationTarget? {
        guard !isTerminated, let target = shell.activationTarget(for: pid) else { return nil }
        switch target {
        case .wayland(let token): return token.isEmpty ? nil : target
        case .x11(let windowID): return windowID == 0 ? nil : target
        }
    }

    func activate() {
        switch target {
        case .wayland(let token): shell.sendXdgActivationToken(token, to: pid)
        case .x11(let windowID): shell.requestNetActiveWindow(windowID)
        case nil: break
        }
    }

    private static func process(_ pid: Int32, _ shell: LinuxProcessShell) -> (name: String, startTime: UInt64)? {
        guard let data = shell.readFile("/proc/\(pid)/stat") else { return nil }
        let stat = String(decoding: data, as: UTF8.self)
        let prefix = "\(pid) ("
        guard stat.hasPrefix(prefix), let end = stat.lastIndex(of: ")") else { return nil }
        let fields = stat[stat.index(after: end)...].split(whereSeparator: \.isWhitespace)
        guard fields.count >= 20, fields[0].count == 1, "RSDTtWPI".contains(fields[0]), let start = UInt64(fields[19]) else { return nil }
        return (String(stat[..<end].dropFirst(prefix.count)), start)
    }

    private static func desktopID(_ pid: Int32, _ executable: String?, _ shell: LinuxProcessShell) -> String? {
        let root = "/proc/\(pid)"
        if let data = shell.readFile(root + "/root/.flatpak-info"),
           let name = value("name", in: "Application", data: data), let id = identifier(name) {
            return id
        }
        if let data = shell.readFile(root + "/cgroup") {
            for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                for unit in line.split(separator: "/").reversed() where unit.hasPrefix("app-") && unit.hasSuffix(".scope") {
                    let parts = unit.dropFirst(4).dropLast(6).split(separator: "-", omittingEmptySubsequences: false)
                    guard (2...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty }) else { continue }
                    let rawID = parts[parts.count - 2]
                    if let id = identifier(rawID.replacingOccurrences(of: "\\x2d", with: "-")) { return id }
                }
            }
        }
        return executable.flatMap(identifier)
    }

    private static func identifier(_ id: String) -> String? {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.allSatisfy({ part in
            !part.isEmpty && part.first?.isNumber == false && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }) else { return nil }
        return id
    }

    static func applicationDirectories(environment: [String: String], homeDirectory: String) -> [String] {
        let home = environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? homeDirectory + "/.local/share"
        let dirs = environment["XDG_DATA_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/share:/usr/share"
        return ([home] + dirs.components(separatedBy: ":")).filter { $0.hasPrefix("/") }.map { $0 + "/applications" }
    }

    private static func desktopName(_ id: String, _ shell: LinuxProcessShell) -> String? {
        for directory in shell.applicationDirectories {
            if let data = shell.readFile(directory + "/" + id + ".desktop") {
                return value("Name", in: "Desktop Entry", data: data).map(decodeDesktopString)
            }
        }
        return nil
    }

    private static func decodeDesktopString(_ raw: String) -> String {
        let escapes: [Unicode.Scalar: Unicode.Scalar] = ["s": " ", "n": "\n", "t": "\t", "r": "\r", "\\": "\\"]
        var scalars = raw.unicodeScalars.makeIterator()
        var decoded = String.UnicodeScalarView()
        while let scalar = scalars.next() {
            if scalar == "\\", let next = scalars.next() {
                if let escaped = escapes[next] { decoded.append(escaped) }
                else { decoded.append(scalar); decoded.append(next) }
            } else {
                decoded.append(scalar)
            }
        }
        return String(decoded)
    }

    private static func value(_ key: String, in group: String, data: Data) -> String? {
        var selected = false
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("[") { selected = text == "[\(group)]" }
            if selected, let separator = text.firstIndex(of: "="), text[..<separator].trimmingCharacters(in: .whitespaces) == key {
                let value = text[text.index(after: separator)...].trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { return value }
            }
        }
        return nil
    }
}
