import Foundation
import Localization
import TelegramContext

public struct LocalAgentWidgetTarget: Equatable {
    public let peer: Int64?
    public let message: Int32

    public init(peer: Int64?, message: Int32) {
        self.peer = peer
        self.message = message
    }
}

public enum LocalAgentWidgetCommand: Equatable {
    case read(maxChars: Int)
    case click(element: Int?, x: Double?, y: Double?, settleMs: Int, maxChars: Int)
    case keys([String], settleMs: Int, maxChars: Int)
    case script(String)
}

public protocol LocalAgentWidgetsEnvironment: AnyObject {
    func liveWidgets() -> [[String: Any]]?
    func widget(_ target: LocalAgentWidgetTarget, _ command: LocalAgentWidgetCommand, timeout: TimeInterval) -> Result<Any, LocalAgentActionError>?
}

public extension LocalAgentWidgetsEnvironment {
    func liveWidgets() -> [[String: Any]]? {
        return nil
    }

    func widget(_ target: LocalAgentWidgetTarget, _ command: LocalAgentWidgetCommand, timeout: TimeInterval) -> Result<Any, LocalAgentActionError>? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    static let assistantChat = "assistant"

    private func widgetTarget(_ params: [String: Any], permissions: LocalAgentPermissions) -> Result<LocalAgentWidgetTarget, LocalAgentActionError> {
        guard let message = LocalAgentActionDispatcher.optionalInt(params["message_id"]) else {
            return .failure(.invalid("message_id is required: the widget's message, from widgets_list or read_messages"))
        }
        if LocalAgentActionDispatcher.string(params["chat"])?.lowercased() == LocalAgentActionDispatcher.assistantChat {
            return .success(LocalAgentWidgetTarget(peer: nil, message: Int32(clamping: message)))
        }
        return chat(params, permissions: permissions).flatMap { chat in
            guard let peer = Int64(chat.id) else {
                return .failure(.invalid("chat has no widgets"))
            }
            return .success(LocalAgentWidgetTarget(peer: peer, message: Int32(clamping: message)))
        }
    }

    private func runWidget(_ target: LocalAgentWidgetTarget, _ command: LocalAgentWidgetCommand) -> Result<Any, LocalAgentActionError> {
        return environment.widget(target, command, timeout: 20) ?? .failure(.failed(L.widgetActions.thisTelegramCanTControlChatWidgets))
    }

    func performWidgets(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        let maxChars = LocalAgentActionDispatcher.int(params["max_chars"], default: 6000, range: 500...20000)
        let settle = LocalAgentActionDispatcher.int(params["wait_ms"], default: 400, range: 0...5000)
        switch action {
        case "widgets_list":
            guard let widgets = environment.liveWidgets() else {
                return .failure(.failed(L.widgetActions.thisTelegramCanTControlChatWidgets))
            }
            let visible = widgets.filter { item in
                guard let chat = item["chat"] as? String, chat != LocalAgentActionDispatcher.assistantChat else {
                    return true
                }
                return !permissions.isBlocked(LocalAgentChat(id: chat, title: item["chat_title"] as? String ?? "", kind: .user, username: nil, unread: nil))
            }
            return confirmIfNeeded(rule, request(L.widgetActions.seeTheWidgetsInYourChats)).map { () -> Any in
                ["widgets": visible, "note": visible.isEmpty ? "No widget is loaded. Open the chat that has one (open_chat) and call widgets_list again." : "running widgets can be read and controlled now; others start when their chat is opened."]
            }
        case "widget_read":
            return widgetTarget(params, permissions: permissions).flatMap { target in
                self.confirmIfNeeded(rule, self.request(L.widgetActions.readAWidget)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.runWidget(target, .read(maxChars: maxChars))
                }
            }
        case "widget_click":
            return widgetTarget(params, permissions: permissions).flatMap { target in
                let element = LocalAgentActionDispatcher.optionalInt(params["element"])
                let x = (params["x"] as? NSNumber)?.doubleValue
                let y = (params["y"] as? NSNumber)?.doubleValue
                if let problem = LocalAgentActionDispatcher.pointProblem(x, y) {
                    return .failure(.invalid(problem))
                }
                guard element != nil || (x != nil && y != nil) else {
                    return .failure(.invalid("pass element (an id from widget_read) or x and y in widget points"))
                }
                return self.confirmIfNeeded(rule, self.request(L.widgetActions.clickInAWidget)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.runWidget(target, .click(element: element, x: x, y: y, settleMs: settle, maxChars: maxChars))
                }
            }
        case "widget_keys":
            return widgetTarget(params, permissions: permissions).flatMap { target in
                let keys = (params["keys"] as? [Any])?.compactMap { $0 as? String } ?? LocalAgentActionDispatcher.string(params["keys"]).map { [$0] } ?? []
                guard (1...40).contains(keys.count) else {
                    return .failure(.invalid("keys is a list of 1 to 40 keys: ArrowLeft, ArrowRight, ArrowUp, ArrowDown, Enter, Space, Escape, Backspace, Tab or one character"))
                }
                return self.confirmIfNeeded(rule, self.request(L.widgetActions.pressKeysInAWidget)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.runWidget(target, .keys(keys, settleMs: settle, maxChars: maxChars))
                }
            }
        case "widget_script":
            return widgetTarget(params, permissions: permissions).flatMap { target in
                guard let script = LocalAgentActionDispatcher.string(params["script"]), !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return .failure(.invalid("script is required: the body of a JavaScript function that returns a JSON value"))
                }
                let preview = script.count > 300 ? String(script.prefix(299)) + "…" : script
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.widgetActions.runCodeInWidget, text: L.widgetActions.runThisInAChat(preview), actionTitle: L.widgetActions.run)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.runWidget(target, .script(script))
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func liveWidgets() -> [[String: Any]]? {
        guard AppActions.isRegistered(.localAgentLiveWidgets) else {
            return nil
        }
        return onMain { [context] in AppActions.perform(.localAgentLiveWidgets, context) }
    }

    func widget(_ target: LocalAgentWidgetTarget, _ command: LocalAgentWidgetCommand, timeout: TimeInterval) -> Result<Any, LocalAgentActionError>? {
        guard AppActions.isRegistered(.localAgentWidgetCommand) else {
            return nil
        }
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<Any, LocalAgentActionError> = .failure(.failed(L.widgetActions.theWidgetDidnTAnswerInTime))
        let lock = NSLock()
        self.onMainAsync { [context] in
            AppActions.perform(.localAgentWidgetCommand, context, (target, command, { outcome in
                lock.lock()
                result = outcome
                lock.unlock()
                semaphore.signal()
            }))
        }
        _ = semaphore.wait(timeout: .now() + timeout)
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}
