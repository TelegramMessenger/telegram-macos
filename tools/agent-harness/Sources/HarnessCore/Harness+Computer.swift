import Foundation
import Virtualization

public struct VMProcess: Equatable, Identifiable {
    public let pid: Int
    public let cpu: Double
    public let memory: Int64
    public let seconds: Int
    public let user: String
    public let command: String

    public var id: Int { pid }

    public var isService: Bool {
        return user == "root" || command.contains("/.harness/") || command.contains("/.hermes/") || command.hasPrefix("hermes ")
    }
}

public struct VMStats: Equatable {
    public let cpus: Int
    public let load: Double
    public let memoryTotal: Int64
    public let memoryAvailable: Int64
    public var swapTotal: Int64 = 0
    public var swapFree: Int64 = 0
    public let diskTotal: Int64
    public let diskFree: Int64
    public let uptime: Int
    public let processes: [VMProcess]

    public static func parse(_ json: String) -> VMStats? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else {
            return nil
        }
        func number(_ key: String, in source: [String: Any] = object) -> Int64 {
            max(0, min((source[key] as? NSNumber)?.int64Value ?? 0, 1 << 50))
        }
        let processes = (object["processes"] as? [[String: Any]] ?? []).map { item in
            VMProcess(pid: Int(number("pid", in: item)), cpu: (item["cpu"] as? NSNumber)?.doubleValue ?? 0, memory: number("memory", in: item), seconds: Int(number("seconds", in: item)), user: item["user"] as? String ?? "", command: item["command"] as? String ?? "")
        }
        var stats = VMStats(cpus: Int(number("cpus")), load: (object["load"] as? NSNumber)?.doubleValue ?? 0, memoryTotal: number("memory_total"), memoryAvailable: number("memory_available"), diskTotal: number("disk_total"), diskFree: number("disk_free"), uptime: Int(number("uptime")), processes: processes)
        stats.swapTotal = number("swap_total")
        stats.swapFree = number("swap_free")
        return stats
    }
}

public struct VMCommandResult: Equatable {
    public let code: Int
    public let seconds: Double
    public let output: String
}

extension Harness {
    private func runInVM(_ action: String, _ params: [String: Any], timeout: TimeInterval) -> Result<String, HarnessFailure> {
        guard widgetRunner.isAppConnected else {
            return .failure(HarnessFailure(isRunning ? "the VM isn't ready yet" : "start the agent first"))
        }
        switch widgetRunner.notify(event: action, params: params, timeout: timeout) {
        case let .success(data):
            return .success(((try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? String) ?? "")
        case let .failure(message):
            return .failure(HarnessFailure(message == ActionBrokerError.timedOut.description ? "the VM didn't answer in time" : message))
        }
    }

    func runIntegrity(_ mode: String, input: Data?) -> Result<String, HarnessFailure> {
        guard guardianRunner.isAppConnected else {
            return .failure(HarnessFailure(isRunning ? "the VM isn't ready yet" : "start the agent first"))
        }
        return Harness.runIntegrity(broker: guardianRunner, mode: mode, input: input)
    }

    static func runIntegrity(broker: ActionBroker, mode: String, input: Data?) -> Result<String, HarnessFailure> {
        switch broker.notify(event: mode, params: GuestGuardian.jobParams(mode: mode, input: input), timeout: TimeInterval(IntegrityWatch.timeout + 45)) {
        case let .success(data):
            return .success(((try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? String) ?? "")
        case let .failure(message):
            return .failure(HarnessFailure(message == ActionBrokerError.timedOut.description ? "the VM didn't answer in time" : message))
        }
    }

    func integrityPrograms(_ found: IntegrityWatch.Programs) -> Bool? {
        let chat = tasks?.deliveryChat(forSession: found.session) ?? found.session
        guard !EvalChats.contains(chat) else {
            return false
        }
        let list = found.programs.prefix(8).map { "• " + $0.label }.joined(separator: "\n") + (found.programs.count > 8 ? "\n…" : "")
        let text = CoreL10n.tr("injectionGuard.integrity.programs", CoreL10n.argument(String(found.programs.count)), CoreL10n.argument(list))
        let confirmation = MacConfirmation(script: "guard-programs", title: CoreL10n.tr("injectionGuard.integrity.programs.title"), text: text)
        if let remembered = rememberedAnswer(confirmation) {
            return remembered
        }
        switch broker.approve(title: confirmation.title, text: text, account: chat) {
        case .allowed:
            return true
        case .declined:
            return false
        case .unanswered:
            return nil
        case .unavailable:
            return confirmMacScript(confirmation)
        }
    }

    public func rememberedAnswer(_ confirmation: MacConfirmation) -> Bool? {
        guard let allowed = rememberedAnswers.answer(for: confirmation) else {
            return nil
        }
        if allowed, isLockdown {
            journal.log("confirm", "\(confirmation.script): Lockdown is on, so the remembered allow for “\(confirmation.title)” is set aside and Dictator asks")
            return nil
        }
        journal.log("confirm", "\(confirmation.script): answered “\(confirmation.title)” with the remembered \(allowed ? "allow" : "don't allow")")
        return allowed
    }

    func integrityNotice(_ notice: IntegrityWatch.Notice, link: AgentLink?) -> Bool? {
        let chat = tasks?.deliveryChat(forSession: notice.session) ?? notice.session
        guard !EvalChats.contains(chat) else {
            return false
        }
        guard !notice.unchecked else {
            tasks?.post(chat: chat, text: CoreL10n.tr("injectionGuard.integrity.unchecked"))
            return nil
        }
        let undone = notice.undone.joined(separator: ", ")
        let failed = notice.failed.joined(separator: ", ")
        var text = notice.undone.isEmpty ? "" : CoreL10n.tr("injectionGuard.integrity.undone", CoreL10n.argument(undone))
        if !notice.failed.isEmpty {
            text += (text.isEmpty ? "" : "\n\n") + CoreL10n.tr("injectionGuard.integrity.failed", CoreL10n.argument(failed))
        }
        if notice.install {
            text += "\n\n" + CoreL10n.tr("injectionGuard.integrity.install")
        }
        guard notice.keepable else {
            tasks?.post(chat: chat, text: text)
            return nil
        }
        switch broker.approve(title: CoreL10n.tr("injectionGuard.integrity.keep"), text: text, account: chat) {
        case .allowed:
            return true
        case .declined, .unanswered:
            return false
        case .unavailable:
            tasks?.post(chat: chat, text: text)
            return nil
        }
    }

    public func vmStats() -> Result<VMStats, HarnessFailure> {
        return runInVM("vm_stats", [:], timeout: 15).flatMap { json in
            VMStats.parse(json).map { .success($0) } ?? .failure(HarnessFailure("the VM sent unreadable stats"))
        }
    }

    public func vmRun(_ command: String, timeout: Int = 120, logged: Bool = true) -> Result<VMCommandResult, HarnessFailure> {
        if logged {
            journal.log("computer", "you ran in the VM: \(command.prefix(200))")
        }
        return integrity.hostCommand { runInVM("vm_exec", ["command": command, "timeout": timeout], timeout: TimeInterval(timeout + 15)) }.flatMap { json in
            guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else {
                return .failure(HarnessFailure("the VM sent an unreadable result"))
            }
            return .success(VMCommandResult(code: (object["code"] as? NSNumber)?.intValue ?? -1, seconds: (object["seconds"] as? NSNumber)?.doubleValue ?? 0, output: object["output"] as? String ?? ""))
        }
    }

    public func vmStop(pid: Int) -> Result<Void, HarnessFailure> {
        journal.log("computer", "you stopped process \(pid) in the VM")
        return runInVM("vm_kill", ["pid": pid], timeout: 15).map { _ in () }
    }

    public var toolboxExtras: ToolboxExtras {
        return ToolboxExtras.load(from: paths.toolboxExtras)
    }
}

extension Harness {
    public var hasDesktop: Bool {
        return plugins.isInstalled(HarnessPlugins.desktopId)
    }

    public var displayMachine: VZVirtualMachine? {
        guard hasDesktop else {
            return nil
        }
        stateLock.lock()
        defer { stateLock.unlock() }
        return currentMachine?.machine
    }

    public var isIdle: Bool {
        stateLock.lock()
        let link = currentLink
        stateLock.unlock()
        let tasksRunning = tasks?.all.contains { $0.status == .running } ?? false
        return (link?.runningCount ?? 0) == 0 && !tasksRunning
    }

    public var isAnswering: Bool {
        stateLock.lock()
        let link = currentLink
        stateLock.unlock()
        return (link?.runningCount ?? 0) > 0
    }
}
