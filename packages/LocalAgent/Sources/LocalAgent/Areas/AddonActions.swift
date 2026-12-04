import Foundation
import LockdownMode
import TelegramContext

public protocol LocalAgentAddonEnvironment: AnyObject {
    func addonTool(_ name: String, _ params: [String: Any]) -> [String: Any]?
}

public extension LocalAgentAddonEnvironment {
    func addonTool(_ name: String, _ params: [String: Any]) -> [String: Any]? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    static let addonActions: Set<String> = [
        "addon_capabilities", "addon_list", "addon_new", "addon_read", "addon_write", "addon_check", "addon_test", "addon_preview",
        "addon_inspect", "addon_apply", "addon_rollback", "addon_history", "addon_set_enabled", "addon_remove", "addon_request_permission", "addon_edit_installed"
    ]

    static let addonBuildActions: Set<String> = ["addon_new", "addon_write", "addon_check", "addon_test", "addon_preview"]
    static let addonConfirmActions: Set<String> = ["addon_apply", "addon_rollback", "addon_set_enabled", "addon_remove", "addon_request_permission", "addon_edit_installed"]
    static let addonWaits: [String: TimeInterval] = ["addon_apply": 175, "addon_rollback": 175, "addon_set_enabled": 175, "addon_remove": 175, "addon_request_permission": 175, "addon_edit_installed": 175]

    func performAddons(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard LocalAgentActionDispatcher.addonActions.contains(action) else {
            return nil
        }
        guard isAuthorized else {
            return .failure(.passcodeLocked)
        }
        if permissions.isLockdown, LocalAgentActionDispatcher.addonBuildActions.contains(action) || LocalAgentActionDispatcher.addonConfirmActions.contains(action) {
            return .failure(.lockdown(action))
        }
        if let category = lockdownCategory, LockdownMode.effectiveRule(for: category, scope: .extended) == .never {
            return .failure(.lockdown(category.rawValue))
        }
        if LocalAgentActionDispatcher.addonConfirmActions.contains(action), params["_quiet"] as? Bool == true {
            return .failure(.wouldAsk)
        }
        var arguments = params.filter { !$0.key.hasPrefix("_") }
        arguments["_reads"] = permissions.rule(for: "read_messages") == .allow
        let call = approval == nil && LocalAgentActionDispatcher.addonConfirmActions.contains(action) ? LocalAgentDeferredCall(action: action, params: params, chatKey: chatKey, agent: callerAgent, fromHook: fromHook) : nil
        let (answer, deferred) = LocalAgentAmbientCall.shared.run(call) { environment.addonTool(action, arguments) }
        if let deferred {
            return .failure(.awaitingApproval(deferred))
        }
        guard let result = answer else {
            return .failure(.failed("Telegram can't build add-ons right now")) //TODOLANG
        }
        guard result["ok"] as? Bool != false else {
            var message = result["error"] as? String ?? "failed"
            if let errors = result["errors"] as? [[String: Any]], errors.count > 1 {
                message += "; also " + errors.dropFirst().prefix(4).map { "\($0["file"] ?? ""):\($0["line"] ?? 0):\($0["column"] ?? 0) \($0["message"] ?? "")" }.joined(separator: "; ")
            }
            if let hint = result["hint"] as? String {
                message += ". " + hint
            }
            if result["kind"] as? String == "declined" {
                return .failure(.declined)
            }
            return .failure(.invalid(message))
        }
        var reply = result
        reply["ok"] = nil
        if action == "addon_preview", let path = reply.removeValue(forKey: "png") as? String {
            defer { try? FileManager.default.removeItem(atPath: path) }
            guard let data = FileManager.default.contents(atPath: path), data.count <= 8 * 1024 * 1024 else {
                return .failure(.failed("Telegram couldn't return the preview image")) //TODOLANG
            }
            reply["name"] = "preview-\(reply["entry"] as? String ?? "addon").png"
            reply["kind"] = LocalAgentFile.Kind.photo.rawValue
            reply["mime_type"] = "image/png"
            reply["bytes"] = data.count
            reply["data"] = LocalAgentPayload(data: data)
        }
        return .success(reply)
    }
}

extension TelegramAgentEnvironment {
    func addonTool(_ name: String, _ params: [String: Any]) -> [String: Any]? {
        guard AppActions.isRegistered(.localAgentAddonTool) else {
            return nil
        }
        let wait = LocalAgentActionDispatcher.addonWaits[name] ?? 55
        let done = DispatchSemaphore(value: 0)
        var result: [String: Any]?
        let run: () -> Void = {
            AppActions.perform(.localAgentAddonTool, self.context, (name, params, { reply in
                result = reply
                done.signal()
            }))
        }
        if Thread.isMainThread {
            run()
            let deadline = Date(timeIntervalSinceNow: wait)
            while result == nil, Date() < deadline {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            return result ?? ["ok": false, "error": "Telegram didn't finish in time"]
        }
        DispatchQueue.main.async(execute: run)
        guard done.wait(timeout: .now() + wait) == .success else {
            return ["ok": false, "error": "Telegram didn't finish in time; check addon_list before trying again"]
        }
        return result
    }
}
