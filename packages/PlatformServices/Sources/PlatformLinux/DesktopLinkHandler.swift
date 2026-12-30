import Foundation

public struct DesktopLinkHandler {
    private let executable: String, menuIcon: String?
    private var installedDesktopFile: String?
    private let files = FileManager.default
    var environment = ProcessInfo.processInfo.environment
    var home = NSHomeDirectory()
    var flatpakInfo = "/.flatpak-info"

    public init(executable: String, installedDesktopFile: String? = nil, menuIcon: String? = nil) {
        (self.executable, self.installedDesktopFile, self.menuIcon) = (executable, installedDesktopFile, menuIcon)
    }

    public func registerUnlessTaken(scheme: String, installedEntry: String) {
        var links = self
        if entry(installedEntry).map(runsProgram) == true { links.installedDesktopFile = installedEntry }
        let type = "x-scheme-handler/" + scheme, own = [links.installedDesktopFile, Self.entryName(scheme)].compactMap { $0 }
        let list = DesktopAssociations(files.contents(atPath: listPath) ?? Data())
        let chosen = list.applications(for: type, in: .defaults).first { own.contains($0) || entry($0) != nil }
        let wasRegistered = list.applications(for: type, in: .added).contains(where: own.contains)
        guard chosen.map(own.contains) ?? (wasRegistered || !isOpened(type, besides: own)) else { return }
        links.register(scheme: scheme)
    }

    func register(scheme: String) {
        guard environment["SNAP"]?.isEmpty != false, !files.fileExists(atPath: flatpakInfo) else { return }
        let type = "x-scheme-handler/" + scheme
        let path = listPath, exists = (try? files.attributesOfItem(atPath: path)) != nil
        guard !exists || files.isWritableFile(atPath: path), let contents = exists ? files.contents(atPath: path) : Data() else { return }
        var list = DesktopAssociations(contents)
        let id = installedDesktopFile ?? Self.entryName(scheme)
        let defaults = list.applications(for: type, in: .defaults), added = list.applications(for: type, in: .added)
        let wasRegistered = added.contains(id)
        guard defaults.isEmpty || !wasRegistered, !list.applications(for: type, in: .removed).contains(id) else { return }
        let entryPath = installedDesktopFile == nil ? directory("XDG_DATA_HOME", fallback: "/.local/share") + "/applications/" + id : nil
        let previousEntry = entryPath.flatMap { files.contents(atPath: $0) }
        if installedDesktopFile == nil {
            guard writeDesktopFile(id, type: type) != nil else { return }
        }
        list.set([id] + defaults.filter { $0 != id }, for: type, in: .defaults)
        if !wasRegistered { list.set(added + [id], for: type, in: .added) }
        guard DesktopEntryText.write(list.data, to: path) else {
            if let entryPath {
                if let previousEntry {
                    _ = DesktopEntryText.write(previousEntry, to: entryPath)
                } else {
                    try? files.removeItem(atPath: entryPath)
                }
            }
            return
        }
    }

    private static func entryName(_ scheme: String) -> String { "org.telegram.LinkHandler.\(scheme).desktop" }

    private var listPath: String { directory("XDG_CONFIG_HOME", fallback: "/.config") + "/mimeapps.list" }

    private var dataDirectories: [String] {
        let system = environment["XDG_DATA_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/share:/usr/share"
        return [directory("XDG_DATA_HOME", fallback: "/.local/share")] + system.split(separator: ":").map(String.init)
    }

    private func entry(_ id: String) -> [String]? {
        guard let data = dataDirectories.lazy.compactMap({ files.contents(atPath: $0 + "/applications/" + id) }).first else { return nil }
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        return lines.contains("Hidden=true") ? nil : lines
    }

    private func runsProgram(_ lines: [String]) -> Bool {
        let argument = DesktopEntryText.argument(executable)
        let quoted = "\"\(argument)\""
        let commands = [argument, quoted, "env " + argument, "env " + quoted, "/bin/sh " + quoted].map { "Exec=" + $0 }
        return lines.contains { line in commands.contains { line == $0 || line.hasPrefix($0 + " ") } }
    }

    private func isOpened(_ type: String, besides own: [String]) -> Bool {
        dataDirectories.flatMap { (try? files.contentsOfDirectory(atPath: $0 + "/applications")) ?? [] }.contains { id in
            id.hasSuffix(".desktop") && !own.contains(id) && entry(id)?.contains { $0.hasPrefix("MimeType=") && $0.dropFirst(9).split(separator: ";").contains(Substring(type)) } == true
        }
    }

    private func writeDesktopFile(_ id: String, type: String) -> String? {
        guard let executable = DesktopEntryText.executable(executable) else { return nil }
        let menu = menuIcon.flatMap(DesktopEntryText.path).map { "Icon=\($0)\nCategories=Network;InstantMessaging;\nStartupWMClass=telegram" }
        let command = "Exec=\(executable.command) %u\nTryExec=\(executable.path)"
        let entry = Data("\(DesktopEntryText.header)Telegram\n\(command)\n\(menu ?? "NoDisplay=true")\nMimeType=\(type);\n".utf8)
        let path = directory("XDG_DATA_HOME", fallback: "/.local/share") + "/applications/" + id
        return files.contents(atPath: path) == entry || DesktopEntryText.write(entry, to: path) ? id : nil
    }

    private func directory(_ variable: String, fallback: String) -> String {
        DesktopEntryText.directory(variable, fallback: fallback, environment: environment, home: home)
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

enum DesktopEntryText {
    static let header = "[Desktop Entry]\nType=Application\nName="
    static func directory(_ variable: String, fallback: String, environment: [String: String], home: String) -> String {
        environment[variable].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + fallback
    }

    @discardableResult static func write(_ data: Data, to path: String) -> Bool {
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: file, options: .atomic)
            return true
        } catch { return false }
    }

    static func path(_ text: String) -> String? {
        guard text.hasPrefix("/"), !text.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return nil }
        return escaped(text, ["\\": #"\\"#])
    }

    static func executable(_ text: String, alwaysQuote: Bool = false) -> (command: String, path: String)? {
        guard let path = Self.path(text), !text.contains("=") else { return nil }
        func has(_ characters: String) -> Bool { text.rangeOfCharacter(from: CharacterSet(charactersIn: characters)) != nil }
        let argument = Self.argument(text)
        let command = (has("%") ? "env " : "") + (alwaysQuote || has(" \"'\\><~|&;$*?#()`") ? "\"\(argument)\"" : argument)
        return (command, path)
    }

    static func argument(_ text: String) -> String {
        escaped(text, ["%": "%%", "\\": #"\\\\"#, "\"": #"\\""#, "`": #"\\`"#, "$": #"\\$"#, "\t": #"\\t"#])
    }

    static func shareExecutable(_ text: String) -> (command: String, path: String)? {
        guard text.contains("=") else { return executable(text, alwaysQuote: true) }
        let script = argument(#"exec "$0" "$@""#)
        return path(text).map { ("/bin/sh -c \"\(script)\" \"\(argument(text))\"", $0) }
    }

    private static func escaped(_ text: String, _ replacements: [Unicode.Scalar: String]) -> String {
        text.unicodeScalars.map { replacements[$0] ?? String($0) }.joined()
    }
}
