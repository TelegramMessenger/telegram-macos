import Foundation

public struct MacScriptParameter {
    public enum Kind {
        case text(maxLength: Int)
        case integer(ClosedRange<Int>)
        case httpsURL
    }

    public let name: String
    public let description: String
    public let kind: Kind
    public let required: Bool

    var schema: [String: Any] {
        switch kind {
        case let .text(maxLength):
            return ["type": "string", "maxLength": maxLength, "description": description]
        case let .integer(range):
            return ["type": "integer", "minimum": range.lowerBound, "maximum": range.upperBound, "description": description]
        case .httpsURL:
            return ["type": "string", "description": description]
        }
    }

    func value(from params: [String: Any]) -> Result<String, MacScriptError> {
        let raw = params[name]
        if raw == nil || raw is NSNull || (raw as? String)?.isEmpty == true {
            return required ? .failure(.invalid("\(name) is required")) : .success("")
        }
        switch kind {
        case let .text(maxLength):
            guard let text = raw as? String else { return .failure(.invalid("\(name) must be text")) }
            guard text.count <= maxLength else { return .failure(.invalid("\(name) is longer than \(maxLength) characters")) }
            return .success(text)
        case let .integer(range):
            let number = (raw as? Int) ?? (raw as? String).flatMap { Int($0) }
            guard let number, range.contains(number) else {
                return .failure(.invalid("\(name) must be a whole number from \(range.lowerBound) to \(range.upperBound)"))
            }
            return .success(String(number))
        case .httpsURL:
            guard let text = raw as? String, text.count <= 2048, let components = URLComponents(string: text),
                  components.scheme?.lowercased() == "https", let host = components.host, !host.isEmpty else {
                return .failure(.invalid("\(name) must be an https:// link"))
            }
            return .success(text)
        }
    }
}

public struct MacScript {
    public let name: String
    public let title: String
    public let description: String
    public let parameters: [MacScriptParameter]
    public let defaultRule: String
    public let source: String

    public var localizedDescription: String {
        switch name {
        case "show_notification": return CoreL10n.tr("macScript.show_notification.description")
        case "set_volume": return CoreL10n.tr("macScript.set_volume.description")
        case "add_reminder": return CoreL10n.tr("macScript.add_reminder.description")
        case "create_note": return CoreL10n.tr("macScript.create_note.description")
        case "today_events": return CoreL10n.tr("macScript.today_events.description")
        case "open_link": return CoreL10n.tr("macScript.open_link.description")
        default: return description
        }
    }

    public var tool: [String: Any] {
        var properties: [String: Any] = [:]
        for parameter in parameters {
            properties[parameter.name] = parameter.schema
        }
        return [
            "name": name,
            "description": description,
            "inputSchema": ["type": "object", "properties": properties, "required": parameters.filter(\.required).map(\.name)]
        ]
    }

    public func arguments(from params: [String: Any]) -> Result<[String], MacScriptError> {
        var values: [String] = []
        for parameter in parameters {
            switch parameter.value(from: params) {
            case let .success(value):
                values.append(value)
            case let .failure(error):
                return .failure(error)
            }
        }
        return .success(values)
    }

    public func confirmationText(arguments: [String]) -> String {
        let details = zip(parameters, arguments).filter { !$0.1.isEmpty }.map { "\($0.0.name): \($0.1)" }
        return ([localizedDescription] + details).joined(separator: "\n")
    }
}

public enum MacScriptError: Error, Equatable, CustomStringConvertible {
    case unknown(String)
    case invalid(String)
    case disabled
    case notAllowed(String)
    case declined
    case failed(String)

    public var description: String {
        switch self {
        case let .unknown(name): return "unknown Mac script \(name)"
        case let .invalid(message): return message
        case .disabled: return "Mac scripts are turned off in Dictator"
        case let .notAllowed(name): return "the user does not allow \(name) in Dictator"
        case .declined: return "The user declined this request."
        case let .failed(message): return "the script failed: \(message)"
        }
    }
}

public enum MacScripts {
    public static let all: [MacScript] = [
        MacScript(
            name: "show_notification",
            title: CoreL10n.tr("macScripts.show.a.notification"),
            description: "Show a macOS notification to the user.",
            parameters: [
                MacScriptParameter(name: "title", description: "Short title.", kind: .text(maxLength: 80), required: true),
                MacScriptParameter(name: "text", description: "Notification text.", kind: .text(maxLength: 300), required: true)
            ],
            defaultRule: "allow",
            source: """
            on run argv
                display notification (item 2 of argv) with title (item 1 of argv)
                return "shown"
            end run
            """
        ),
        MacScript(
            name: "set_volume",
            title: CoreL10n.tr("macScripts.set.the.output.volume"),
            description: "Set the Mac's output volume.",
            parameters: [
                MacScriptParameter(name: "level", description: "Volume from 0 to 100.", kind: .integer(0 ... 100), required: true)
            ],
            defaultRule: "allow",
            source: """
            on run argv
                set volume output volume ((item 1 of argv) as integer)
                return "volume " & (item 1 of argv)
            end run
            """
        ),
        MacScript(
            name: "add_reminder",
            title: CoreL10n.tr("macScripts.add.a.reminder"),
            description: "Add a reminder to the user's default list in Reminders.",
            parameters: [
                MacScriptParameter(name: "title", description: "What to remember.", kind: .text(maxLength: 200), required: true),
                MacScriptParameter(name: "notes", description: "Optional details.", kind: .text(maxLength: 1000), required: false)
            ],
            defaultRule: "confirm",
            source: """
            on run argv
                tell application "Reminders"
                    make new reminder with properties {name:(item 1 of argv), body:(item 2 of argv)}
                end tell
                return "added"
            end run
            """
        ),
        MacScript(
            name: "create_note",
            title: CoreL10n.tr("macScripts.create.a.note"),
            description: "Create a note in the Notes app.",
            parameters: [
                MacScriptParameter(name: "title", description: "Note title.", kind: .text(maxLength: 200), required: true),
                MacScriptParameter(name: "text", description: "Note text.", kind: .text(maxLength: 8000), required: true)
            ],
            defaultRule: "confirm",
            source: """
            on run argv
                tell application "Notes"
                    make new note with properties {name:(item 1 of argv), body:(item 2 of argv)}
                end tell
                return "created"
            end run
            """
        ),
        MacScript(
            name: "today_events",
            title: CoreL10n.tr("macScripts.read.today.s.calendar"),
            description: "List today's events from the Calendar app (time and title).",
            parameters: [],
            defaultRule: "confirm",
            source: """
            on run argv
                set dayStart to current date
                set time of dayStart to 0
                set dayEnd to dayStart + 86400
                set output to ""
                tell application "Calendar"
                    repeat with eachCalendar in calendars
                        repeat with eachEvent in (every event of eachCalendar whose start date ≥ dayStart and start date < dayEnd)
                            set output to output & (time string of (start date of eachEvent)) & "  " & (summary of eachEvent) & linefeed
                        end repeat
                    end repeat
                end tell
                if output is "" then return "no events today"
                return output
            end run
            """
        ),
        MacScript(
            name: "open_link",
            title: CoreL10n.tr("macScripts.open.a.link"),
            description: "Open an https link in the user's default browser.",
            parameters: [
                MacScriptParameter(name: "url", description: "An https:// link.", kind: .httpsURL, required: true)
            ],
            defaultRule: "confirm",
            source: """
            on run argv
                open location (item 1 of argv)
                return "opened"
            end run
            """
        )
    ]

    public static func script(named name: String) -> MacScript? {
        all.first { $0.name == name }
    }

    public static var tools: [[String: Any]] {
        all.map(\.tool)
    }
}

public struct MacPermissions: Equatable {
    public var enabled = true
    public var scripts: [String: String] = Dictionary(uniqueKeysWithValues: MacScripts.all.map { ($0.name, $0.defaultRule) })

    public init() {
    }

    public func rule(for name: String) -> String {
        guard enabled, let rule = scripts[name], TelegramPermissions.rules.contains(rule) else {
            return "deny"
        }
        return rule
    }

    public static func load(from url: URL) throws -> MacPermissions {
        let permissions = try loadUnsealed(from: url)
        guard let seal = StateSeal.current else {
            return permissions
        }
        return seal.resolve(permissions, at: url) { try? $0.save(to: url) }
    }

    public static func loadUnsealed(from url: URL) throws -> MacPermissions {
        var permissions = MacPermissions()
        guard let data = try? Data(contentsOf: url) else {
            return permissions
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HarnessError.invalidArgument("\(url.path) is not a JSON object")
        }
        permissions.enabled = object["enabled"] as? Bool ?? true
        for (name, rule) in object["scripts"] as? [String: String] ?? [:] where permissions.scripts[name] != nil {
            permissions.scripts[name] = rule
        }
        return permissions
    }

    public func save(to url: URL) throws {
        let object: [String: Any] = ["enabled": enabled, "scripts": scripts]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
        chmod(url.path, 0o600)
        StateSeal.current?.didWrite(self, at: url)
    }

    private static let changeLock = NSLock()

    @discardableResult
    public static func change(at url: URL, _ body: (inout MacPermissions) throws -> Void) throws -> MacPermissions {
        try StateSeal.refuseWhileLocked(url)
        changeLock.lock()
        defer { changeLock.unlock() }
        var permissions = try load(from: url)
        try body(&permissions)
        try permissions.save(to: url)
        return permissions
    }

    public mutating func apply(_ arguments: [String]) throws {
        switch arguments.first {
        case "set":
            guard arguments.count == 3, scripts[arguments[1]] != nil, TelegramPermissions.rules.contains(arguments[2]) else {
                throw HarnessError.invalidArgument("usage: mac set <\(scripts.keys.sorted().joined(separator: "|"))> <allow|confirm|deny>")
            }
            scripts[arguments[1]] = arguments[2]
        case "enable":
            enabled = true
        case "disable":
            enabled = false
        case "reset":
            self = MacPermissions()
        default:
            throw HarnessError.invalidArgument("usage: mac show|set|enable|disable|reset")
        }
    }

    public var summary: String {
        var lines = ["Mac scripts for the agent: \(enabled ? "enabled" : "disabled")"]
        for script in MacScripts.all {
            lines.append("  \(script.name.padding(toLength: 18, withPad: " ", startingAt: 0)) \(scripts[script.name] ?? "deny")")
        }
        return lines.joined(separator: "\n")
    }
}

public protocol MacScriptExecutor {
    func run(source: String, arguments: [String], timeout: TimeInterval) -> Result<String, MacScriptError>
}

public struct OsascriptExecutor: MacScriptExecutor {
    public init() {
    }

    public func run(source: String, arguments: [String], timeout: TimeInterval) -> Result<String, MacScriptError> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source] + arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return .failure(.failed(error.localizedDescription))
        }
        var outputData = Data()
        var errorData = Data()
        let readers = DispatchGroup()
        DispatchQueue.global().async(group: readers) { outputData = output.fileHandleForReading.readDataToEndOfFile() }
        DispatchQueue.global().async(group: readers) { errorData = errors.fileHandleForReading.readDataToEndOfFile() }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return .failure(.failed("timed out after \(Int(timeout))s"))
        }
        readers.wait()
        let text = String(data: outputData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard process.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .failure(.failed(message.isEmpty ? "exit status \(process.terminationStatus)" : String(message.prefix(400))))
        }
        return .success(String(text.prefix(8000)))
    }
}

public struct MacConfirmation: Equatable, Sendable {
    public let script: String
    public let title: String
    public let text: String
    public var subject: String?
    public var remembers: Bool

    public init(script: String, title: String, text: String, subject: String? = nil, remembers: Bool = true) {
        self.script = script
        self.title = title
        self.text = text
        self.subject = subject
        self.remembers = remembers && script != "accessibility"
    }

    public var memoryKey: String? {
        return remembers ? script + "\u{1f}" + (subject ?? title) : nil
    }
}

public final class MacScriptBroker {
    public static let timeout: TimeInterval = 60

    private let permissions: () -> MacPermissions?
    private let executor: MacScriptExecutor
    private let confirm: (MacConfirmation) -> Bool
    private let journal: Journal

    public init(permissions: @escaping () -> MacPermissions?, executor: MacScriptExecutor = OsascriptExecutor(), journal: Journal, confirm: @escaping (MacConfirmation) -> Bool) {
        self.permissions = permissions
        self.executor = executor
        self.confirm = confirm
        self.journal = journal
    }

    public func call(name: String, paramsJSON: Data) -> ActionOutcome {
        switch perform(name: name, paramsJSON: paramsJSON) {
        case let .success(text):
            journal.log("mac", "\(name) ← ok")
            return .success((try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed])) ?? Data("\"\"".utf8))
        case let .failure(error):
            journal.log("mac", "\(name) ← \(error)")
            return .failure(error.description)
        }
    }

    func perform(name: String, paramsJSON: Data) -> Result<String, MacScriptError> {
        guard let script = MacScripts.script(named: name) else {
            return .failure(.unknown(name))
        }
        guard let params = (try? JSONSerialization.jsonObject(with: paramsJSON.isEmpty ? Data("{}".utf8) : paramsJSON)) as? [String: Any] else {
            return .failure(.invalid("parameters must be a json object"))
        }
        guard let permissions = permissions() else {
            return .failure(.disabled)
        }
        guard permissions.enabled else {
            return .failure(.disabled)
        }
        let rule = permissions.rule(for: name)
        if rule == "deny" {
            return .failure(.notAllowed(name))
        }
        let arguments: [String]
        switch script.arguments(from: params) {
        case let .success(values):
            arguments = values
        case let .failure(error):
            return .failure(error)
        }
        if rule == "confirm" {
            journal.log("mac", "\(name): asking the user")
            guard confirm(MacConfirmation(script: name, title: script.title, text: script.confirmationText(arguments: arguments))) else {
                return .failure(.declined)
            }
        }
        journal.log("mac", "\(name) running")
        return executor.run(source: script.source, arguments: arguments, timeout: MacScriptBroker.timeout)
    }
}
