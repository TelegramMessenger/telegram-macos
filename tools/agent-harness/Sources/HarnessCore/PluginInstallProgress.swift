import Foundation

public enum PluginInstallEvent: Equatable {
    case waiting
    case stopping
    case preparing(disk: Int, disks: Int)
    case booting
    case guest(String)
    case restarting
    case finished
    case failed(String)
    case cancelled
}

public struct PluginInstallProgress: Equatable {
    public enum Stage: String, Equatable {
        case waiting
        case stopping
        case preparing
        case booting
        case network
        case installing
        case environment
        case pip
        case model
        case service
        case restarting
        case done
        case failed
        case cancelled
    }

    public static let marker = "HARNESS_PROGRESS"
    public static let logLimit = 40

    public let plugin: String
    public let name: String
    public let startedAt: Date
    public private(set) var stage: Stage
    public private(set) var note: String?
    public private(set) var bytes: Int64?
    public private(set) var total: Int64?
    public private(set) var disk = 1
    public private(set) var disks = 1
    public private(set) var message: String?
    public private(set) var finishedAt: Date?
    public private(set) var log: [String] = []

    public init(plugin: String, name: String, startedAt: Date = Date(), stage: Stage = .preparing) {
        self.plugin = plugin
        self.name = name
        self.startedAt = startedAt
        self.stage = stage
    }

    public var isActive: Bool {
        stage != .done && stage != .failed && stage != .cancelled
    }

    public var canCancel: Bool {
        isActive && stage != .restarting
    }

    public var fraction: Double? {
        guard isActive, let bytes, let total, total > 0 else {
            return nil
        }
        return min(max(Double(bytes) / Double(total), 0), 0.99)
    }

    public func elapsed(at date: Date = Date()) -> TimeInterval {
        max(0, (finishedAt ?? date).timeIntervalSince(startedAt))
    }

    public static func megabytes(_ bytes: Int64) -> String {
        String(Int((Double(bytes) / 1_000_000).rounded()))
    }

    private static func localizedMegabytes(_ bytes: Int64) -> String {
        CoreL10n.argument(Int((Double(bytes) / 1_000_000).rounded()))
    }

    public var label: String {
        switch stage {
        case .waiting: return CoreL10n.tr("pluginInstallProgress.waiting.for.the.agent.to.finish.its.task") //TODOLANG
        case .stopping: return CoreL10n.tr("pluginInstallProgress.stopping.the.agent") //TODOLANG
        case .preparing: return CoreL10n.tr("pluginInstallProgress.preparing.the.vm.disk") //TODOLANG
        case .booting: return CoreL10n.tr("pluginInstallProgress.starting.the.install.vm") //TODOLANG
        case .network: return CoreL10n.tr("pluginInstallProgress.waiting.for.the.network") //TODOLANG
        case .installing: return note.map { CoreL10n.diagnostic($0).prefix(1).uppercased() + CoreL10n.diagnostic($0).dropFirst() + "…" } ?? CoreL10n.tr("plugin.installing.named", name) //TODOLANG
        case .environment: return CoreL10n.tr("pluginInstallProgress.creating.the.python.environment") //TODOLANG
        case .pip:
            if let bytes, bytes > 0 {
                return CoreL10n.tr("pluginInstallProgress.installing.faster.whisper.mb.so.far", CoreL10n.argument(PluginInstallProgress.localizedMegabytes(bytes))) //TODOLANG
            }
            return CoreL10n.tr("pluginInstallProgress.installing.faster.whisper") //TODOLANG
        case .model:
            if let bytes, let total, total > 0 {
                return CoreL10n.tr("pluginInstallProgress.downloading.the.speech.model.of.mb", CoreL10n.argument(PluginInstallProgress.localizedMegabytes(min(bytes, total))), CoreL10n.argument(PluginInstallProgress.localizedMegabytes(total))) //TODOLANG
            }
            return CoreL10n.tr("pluginInstallProgress.downloading.the.speech.model") //TODOLANG
        case .service: return CoreL10n.tr("pluginInstallProgress.starting.the.transcription.service") //TODOLANG
        case .restarting: return CoreL10n.tr("pluginInstallProgress.starting.the.agent") //TODOLANG
        case .done: return CoreL10n.tr("pluginInstallProgress.is.installed", CoreL10n.argument(name)) //TODOLANG
        case .failed: return message.map { CoreL10n.diagnostic($0) } ?? CoreL10n.tr("pluginInstallProgress.couldn.t.be.installed", CoreL10n.argument(name)) //TODOLANG
        case .cancelled: return CoreL10n.tr("pluginInstallProgress.install.cancelled") //TODOLANG
        }
    }

    public var englishLabel: String {
        switch stage {
        case .waiting: return "Waiting for the agent to finish its task…" //TODOLANG
        case .stopping: return "Stopping the agent…" //TODOLANG
        case .preparing: return "Preparing the VM disk…" //TODOLANG
        case .booting: return "Starting the install VM…" //TODOLANG
        case .network: return "Waiting for the network…" //TODOLANG
        case .installing: return note.map { $0.prefix(1).uppercased() + $0.dropFirst() + "…" } ?? "Installing \(name)…" //TODOLANG
        case .environment: return "Creating the Python environment…" //TODOLANG
        case .pip:
            if let bytes, bytes > 0 {
                return "Installing faster-whisper (\(PluginInstallProgress.megabytes(bytes)) MB so far)…" //TODOLANG
            }
            return "Installing faster-whisper…" //TODOLANG
        case .model:
            if let bytes, let total, total > 0 {
                return "Downloading the speech model (\(PluginInstallProgress.megabytes(min(bytes, total))) of \(PluginInstallProgress.megabytes(total)) MB)…" //TODOLANG
            }
            return "Downloading the speech model…" //TODOLANG
        case .service: return "Starting the transcription service…" //TODOLANG
        case .restarting: return "Starting the agent…" //TODOLANG
        case .done: return "\(name) is installed" //TODOLANG
        case .failed: return message ?? "\(name) couldn't be installed" //TODOLANG
        case .cancelled: return "Install cancelled" //TODOLANG
        }
    }
    public var step: String? {
        guard isActive, disks > 1, [.preparing, .booting, .network, .installing, .environment, .pip, .model, .service].contains(stage) else {
            return nil
        }
        return disk == 1 ? CoreL10n.tr("pluginInstallProgress.step.1.of.the.clean.vm.snapshot", CoreL10n.argument(disks)) : CoreL10n.tr("pluginInstallProgress.step.of.the.agent.s.current.disk", CoreL10n.argument(disk), CoreL10n.argument(disks)) //TODOLANG
    }

    public struct Marker: Equatable {
        public var stage: Stage
        public var bytes: Int64?
        public var total: Int64?
    }

    public static func marker(in text: String) -> Marker? {
        guard let range = text.range(of: marker) else {
            return nil
        }
        var fields: [String: String] = [:]
        for part in text[range.upperBound...].split(separator: " ") {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2 {
                fields[String(pair[0])] = String(pair[1])
            }
        }
        guard let name = fields["stage"], let stage = Stage(rawValue: name) else {
            return nil
        }
        return Marker(stage: stage, bytes: fields["bytes"].flatMap { Int64($0) }, total: fields["total"].flatMap { Int64($0) })
    }

    @discardableResult
    public mutating func apply(_ event: PluginInstallEvent, at date: Date = Date()) -> Bool {
        guard isActive else {
            return false
        }
        let before = self
        switch event {
        case .waiting:
            move(.waiting)
        case .stopping:
            move(.stopping)
        case let .preparing(disk, disks):
            self.disk = max(1, disk)
            self.disks = max(self.disk, disks)
            move(.preparing)
        case .booting:
            if stage == .preparing {
                move(.booting)
            }
        case let .guest(text):
            guest(text)
        case .restarting:
            move(.restarting)
        case .finished:
            move(.done)
            finishedAt = date
        case let .failed(reason):
            move(.failed)
            message = reason
            finishedAt = date
        case .cancelled:
            move(.cancelled)
            finishedAt = date
        }
        return self != before
    }

    private mutating func move(_ next: Stage) {
        if next != stage {
            bytes = nil
            total = nil
        }
        stage = next
    }

    private mutating func guest(_ text: String) {
        if let marker = PluginInstallProgress.marker(in: text) {
            guard ![.done, .failed, .cancelled, .waiting, .stopping, .restarting].contains(marker.stage) else {
                return
            }
            move(marker.stage)
            if let bytes = marker.bytes {
                self.bytes = max(self.bytes ?? 0, bytes)
            }
            if let total = marker.total {
                self.total = total
            }
            return
        }
        let line = text.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else {
            return
        }
        log.append(line)
        if log.count > PluginInstallProgress.logLimit {
            log.removeFirst(log.count - PluginInstallProgress.logLimit)
        }
        guard let detail = PluginInstallProgress.detail(line, plugin: plugin) else {
            return
        }
        if detail == "waiting for the network" {
            move(.network)
        } else if detail.hasPrefix("failed: ") {
            note = String(detail.dropFirst("failed: ".count))
        } else if [.preparing, .booting, .network, .installing].contains(stage) {
            move(.installing)
            note = detail
        } else {
            note = detail
        }
    }

    static func detail(_ line: String, plugin: String) -> String? {
        let prefix = "plugin \(plugin): "
        guard line.hasPrefix(prefix) else {
            return nil
        }
        return String(line.dropFirst(prefix.count))
    }
}
