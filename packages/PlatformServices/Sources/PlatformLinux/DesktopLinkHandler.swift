import Foundation

public struct DesktopLinkHandler {
    private let executable: String
    private let installedDesktopFile: String?
    private let menuIcon: String?
    private let files = FileManager.default
    var environment = ProcessInfo.processInfo.environment
    var home = NSHomeDirectory()
    var flatpakInfo = "/.flatpak-info"

    public init(executable: String, installedDesktopFile: String? = nil, menuIcon: String? = nil) {
        self.executable = executable
        self.installedDesktopFile = installedDesktopFile
        self.menuIcon = menuIcon
    }

    func register(scheme: String) {
        guard environment["SNAP"]?.isEmpty != false, !files.fileExists(atPath: flatpakInfo) else { return }
        let type = "x-scheme-handler/" + scheme
        guard let id = installedDesktopFile ?? writeDesktopFile("org.telegram.LinkHandler.\(scheme).desktop", type: type) else { return }
        let path = directory("XDG_CONFIG_HOME", fallback: "/.config") + "/mimeapps.list"
        let exists = (try? files.attributesOfItem(atPath: path)) != nil
        guard !exists || files.isWritableFile(atPath: path), let contents = exists ? files.contents(atPath: path) : Data() else { return }
        var list = DesktopAssociations(contents)
        let defaults = list.applications(for: type, in: .defaults)
        let added = list.applications(for: type, in: .added)
        let wasRegistered = added.contains(id)
        guard defaults.isEmpty || !wasRegistered, !list.applications(for: type, in: .removed).contains(id) else { return }
        list.set([id] + defaults.filter { $0 != id }, for: type, in: .defaults)
        if !wasRegistered { list.set(added + [id], for: type, in: .added) }
        write(list.data, to: path)
    }

    private func writeDesktopFile(_ id: String, type: String) -> String? {
        guard Self.isPath(executable), !executable.contains("=") else { return nil }
        let menu = menuIcon.flatMap { Self.isPath($0) ? "Icon=\(Self.escaped($0, ["\\": #"\\"#]))\nCategories=Network;InstantMessaging;\nStartupWMClass=telegram" : nil }
        let entry = Data("""
        [Desktop Entry]
        Type=Application
        Name=Telegram
        Exec=\(command) %u
        TryExec=\(Self.escaped(executable, ["\\": #"\\"#]))
        \(menu ?? "NoDisplay=true")
        MimeType=\(type);

        """.utf8)
        let path = directory("XDG_DATA_HOME", fallback: "/.local/share") + "/applications/" + id
        return files.contents(atPath: path) == entry || write(entry, to: path) ? id : nil
    }

    private var command: String {
        func has(_ characters: String) -> Bool { executable.rangeOfCharacter(from: CharacterSet(charactersIn: characters)) != nil }
        let argument = Self.escaped(executable, ["%": "%%", "\\": #"\\\\"#, "\"": #"\\""#, "`": #"\\`"#, "$": #"\\$"#])
        return (has("%") ? "env " : "") + (has(" \"'\\><~|&;$*?#()`") ? "\"\(argument)\"" : argument)
    }

    private static func isPath(_ text: String) -> Bool {
        text.hasPrefix("/") && !text.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }

    private static func escaped(_ text: String, _ replacements: [Unicode.Scalar: String]) -> String {
        text.unicodeScalars.map { replacements[$0] ?? String($0) }.joined()
    }

    private func directory(_ variable: String, fallback: String) -> String {
        environment[variable].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + fallback
    }

    @discardableResult private func write(_ data: Data, to path: String) -> Bool {
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        do {
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

private struct DesktopAssociations {
    enum Group: String {
        case defaults = "[Default Applications]"
        case added = "[Added Associations]"
        case removed = "[Removed Associations]"
    }

    private var lines: [Data]

    init(_ data: Data) { lines = data.split(separator: 10, omittingEmptySubsequences: false) }

    var data: Data { Data(lines.joined(separator: [10])) }

    func applications(for type: String, in group: Group) -> [String] { find(type, in: group).applications }

    mutating func set(_ applications: [String], for type: String, in group: Group) {
        let found = find(type, in: group)
        let line = Data("\(type)=\(applications.joined(separator: ";"));".utf8)
        found.entries.reversed().forEach { lines.remove(at: $0) }
        if let index = found.entries.first ?? found.end { return lines.insert(line, at: index) }
        if lines.last?.isEmpty == true { lines.removeLast() }
        if !lines.isEmpty { lines.append(Data()) }
        lines += [Data(group.rawValue.utf8), line, Data()]
    }

    private func find(_ type: String, in group: Group) -> (applications: [String], entries: [Int], end: Int?) {
        var applications: [String] = [], entries: [Int] = [], end: Int?, isInside = false
        for (index, line) in lines.enumerated() {
            let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("[") {
                isInside = text == group.rawValue
                if isInside { end = index + 1 }
            } else if isInside, let equals = text.firstIndex(of: "=") {
                end = index + 1
                guard text[..<equals].trimmingCharacters(in: .whitespaces) == type else { continue }
                entries.append(index)
                applications += text[text.index(after: equals)...].split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            }
        }
        return (applications, entries, end)
    }
}
