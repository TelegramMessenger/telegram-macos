import Foundation

public struct HarnessPaths {
    public let root: URL
    public let isStandardRoot: Bool
    private let storageLocation = HarnessStorageLocation()

    static var homeOverride: String? {
        #if DEBUG
        return ProcessInfo.processInfo.environment["AGENT_HARNESS_HOME"]
        #else
        return nil
        #endif
    }

    public init(root: URL? = nil) {
        if let root {
            self.root = root
            self.isStandardRoot = false
        } else if let override = HarnessPaths.homeOverride, !override.isEmpty {
            self.root = URL(fileURLWithPath: override, isDirectory: true)
            self.isStandardRoot = false
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.root = support.appendingPathComponent("AgentHarness", isDirectory: true)
            self.isStandardRoot = true
        }
        storageLocation.url = HarnessPaths.storedLocation(in: self.root)
    }

    static func storedLocation(in root: URL) -> URL? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("config.json")),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let value = object["vmLocation"] as? String, !value.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: value, isDirectory: true)
    }

    public var storageRoot: URL { storageLocation.url ?? root }
    public var externalStorage: URL? { storageLocation.url }

    public func useStorage(_ url: URL?) {
        storageLocation.url = url
    }

    public var storageAvailability: VMStorage.Availability {
        VMStorage.availability(location: storageLocation.url) { FileManager.default.fileExists(atPath: $0) }
    }

    public var storageProblem: String? {
        if case let .missing(volume) = storageAvailability {
            return VMStorage.missingMessage(volume: volume, language: "en")
        }
        return nil
    }

    public var localizedStorageProblem: String? {
        if case let .missing(volume) = storageAvailability {
            return VMStorage.missingMessage(volume: volume)
        }
        return nil
    }

    public var config: URL { root.appendingPathComponent("config.json") }
    public var googleOAuth: URL { root.appendingPathComponent(GoogleOAuthClient.fileName) }
    public var journal: URL { root.appendingPathComponent("journal.log") }
    public var usage: URL { root.appendingPathComponent("usage.json") }
    public var sessions: URL { root.appendingPathComponent("sessions.json") }
    public var backgroundTasks: URL { root.appendingPathComponent("tasks.json") }
    public var incidents: URL { root.appendingPathComponent("incidents.json") }
    public var evals: URL { root.appendingPathComponent("evals.jsonl") }
    public var pendingRequests: URL { root.appendingPathComponent("pending-requests.json") }
    public var widgets: URL { root.appendingPathComponent("widgets", isDirectory: true) }
    public var agentSocket: URL { root.appendingPathComponent("agent.sock") }
    public var telegramPermissions: URL { root.appendingPathComponent("telegram-permissions.json") }
    public var macPermissions: URL { root.appendingPathComponent("mac-permissions.json") }
    public var dictation: URL { root.appendingPathComponent("dictation.json") }

    public static let telegramAppGroup = "6N38VWS5BX.ru.keepcoder.Telegram"
    public static let sandboxedSocketName = "agent-harness.sock"
    public static let sandboxedTelegramFolderName = "AgentHarness"

    public static func sandboxedTelegramFolder(home: URL = FileManager.default.homeDirectoryForCurrentUser, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL? {
        let group = home
            .appendingPathComponent("Library/Group Containers", isDirectory: true)
            .appendingPathComponent(HarnessPaths.telegramAppGroup, isDirectory: true)
        guard exists(group.path) else { return nil }
        return group.appendingPathComponent(sandboxedTelegramFolderName, isDirectory: true)
    }

    public var sandboxedTelegramPermissions: URL? {
        guard isStandardRoot else { return nil }
        return HarnessPaths.sandboxedTelegramFolder()?.appendingPathComponent(telegramPermissions.lastPathComponent)
    }

    public var telegramActivityLogs: [URL] {
        var logs = [TelegramActivityLog.url(root: root), TelegramBotSecurityLog.url(root: root)]
        if isStandardRoot, let folder = HarnessPaths.sandboxedTelegramFolder() {
            logs.append(TelegramActivityLog.url(root: folder))
        }
        return logs
    }

    public var sandboxedTelegramSocket: URL? {
        let group = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers", isDirectory: true)
            .appendingPathComponent(HarnessPaths.telegramAppGroup, isDirectory: true)
        guard FileManager.default.fileExists(atPath: group.path) else { return nil }
        return group.appendingPathComponent(HarnessPaths.sandboxedSocketName)
    }

    public var cache: URL { storageRoot.appendingPathComponent("cache", isDirectory: true) }
    public var imageArchive: URL { cache.appendingPathComponent("debian-genericcloud-arm64.tar.xz") }

    public var vm: URL { storageRoot.appendingPathComponent("vm", isDirectory: true) }
    public var baseDisk: URL { vm.appendingPathComponent("base.raw") }
    public var disk: URL { vm.appendingPathComponent("disk.raw") }
    public var seed: URL { vm.appendingPathComponent("seed.iso") }
    public var efiVariables: URL { vm.appendingPathComponent("efi-variables") }
    public var machineIdentifier: URL { vm.appendingPathComponent("machine-identifier") }
    public var console: URL { vm.appendingPathComponent("console.log") }
    public var previousConsole: URL { vm.appendingPathComponent("console.previous.log") }
    public var runningMarker: URL { vm.appendingPathComponent("running") }
    public var diskBackup: URL { vm.appendingPathComponent("disk-before-reset.raw") }
    public var diskBeforeUpdate: URL { vm.appendingPathComponent("disk-before-update.raw") }
    public var updateInProgress: URL { vm.appendingPathComponent("agent-update-in-progress") }
    public var imageInfo: URL { vm.appendingPathComponent("image.json") }
    public var maintenanceDisk: URL { vm.appendingPathComponent("maintenance.raw") }
    public var plugins: URL { root.appendingPathComponent("plugins.json") }
    public var toolboxExtras: URL { root.appendingPathComponent("toolbox.json") }

    public var imageVersion: Int {
        guard isProvisioned else { return 0 }
        guard let data = try? Data(contentsOf: imageInfo),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return 1 }
        return object["version"] as? Int ?? 1
    }

    public func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        guard storageProblem == nil else {
            return
        }
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vm, withIntermediateDirectories: true)
    }

    public var isProvisioned: Bool {
        FileManager.default.fileExists(atPath: baseDisk.path)
    }
}
