import Foundation
import Localization
import LockdownMode
import SwiftSignalKit

public struct LocalAgentMiniApp: Equatable {
    public let id: Int
    public let kind: String
    public let title: String
    public let url: String
    public let bot: String?
    public let mainButton: String?
    public let secondaryButton: String?
    public let hasBackButton: Bool
    public let hasSettings: Bool
    public let isFront: Bool

    public init(id: Int, kind: String, title: String, url: String, bot: String?, mainButton: String?, secondaryButton: String?, hasBackButton: Bool, hasSettings: Bool, isFront: Bool) {
        self.id = id
        self.kind = kind
        self.title = title
        self.url = url
        self.bot = bot
        self.mainButton = mainButton
        self.secondaryButton = secondaryButton
        self.hasBackButton = hasBackButton
        self.hasSettings = hasSettings
        self.isFront = isFront
    }

    var lockdownCategory: LockdownMode.Category? {
        return kind == "website" || kind == "instant_view" ? nil : .miniApps
    }

    public var json: [String: Any] {
        var object: [String: Any] = ["app": id, "kind": kind, "title": title, "url": LocalAgentMiniApp.displayURL(url), "front": isFront]
        object["bot"] = bot
        var buttons: [String] = []
        if let mainButton {
            buttons.append("main: \(mainButton)")
        }
        if let secondaryButton {
            buttons.append("secondary: \(secondaryButton)")
        }
        if hasBackButton {
            buttons.append("back")
        }
        if hasSettings {
            buttons.append("settings")
        }
        if !buttons.isEmpty {
            object["telegram_buttons"] = buttons
        }
        return object
    }

    public static func displayURL(_ url: String) -> String {
        guard var components = URLComponents(string: url) else {
            return url
        }
        components.fragment = nil
        components.query = nil
        return components.string ?? url
    }
}

public protocol LocalAgentMiniAppsEnvironment: AnyObject {
    func miniApps() -> [LocalAgentMiniApp]?
    func runInMiniApp(_ id: Int, script: String, arguments: [String: Any], pageWorld: Bool) -> Result<Any?, LocalAgentActionError>
    func pressInMiniApp(_ id: Int, control: String) -> Bool
    func readMiniAppText(_ id: Int, limit: Int) -> String?
}

public extension LocalAgentMiniAppsEnvironment {
    func miniApps() -> [LocalAgentMiniApp]? {
        return nil
    }

    func runInMiniApp(_ id: Int, script: String, arguments: [String: Any], pageWorld: Bool) -> Result<Any?, LocalAgentActionError> {
        return .failure(.failed("mini apps are not supported here"))
    }

    func pressInMiniApp(_ id: Int, control: String) -> Bool {
        return false
    }

    func readMiniAppText(_ id: Int, limit: Int) -> String? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    static let miniAppControls = ["main", "secondary", "back", "settings", "reload"]
    static let readOnlyMiniAppKind = "instant_view"
    static let sensitiveMiniAppWords = ["pay", "buy", "purchase", "checkout", "order", "send", "transfer", "withdraw", "deposit", "donate", "tip", "stake", "swap", "sell", "trade", "bet", "approve", "sign", "confirm", "subscribe", "delete", "remove", "connect wallet", "оплат", "купить", "отправ", "перев", "вывес", "подтверд", "удал"]

    static func isSensitiveMiniAppLabel(_ label: String) -> Bool {
        let lowered = label.lowercased()
        let words = lowered.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return sensitiveMiniAppWords.contains { word in
            if word.contains(" ") || word.unicodeScalars.contains(where: { $0.value > 0x7F }) {
                return lowered.contains(word)
            }
            return words.contains(where: { $0 == word || $0.hasPrefix(word) && $0.count <= word.count + 3 })
        }
    }

    private func miniApp(_ params: [String: Any]) -> Result<LocalAgentMiniApp, LocalAgentActionError> {
        guard let apps = environment.miniApps() else {
            return .failure(.failed(L10n.miniAppActionsControlUnavailable))
        }
        let app: LocalAgentMiniApp
        if let id = LocalAgentActionDispatcher.optionalInt(params["app"]) {
            guard let selected = apps.first(where: { $0.id == id }) else {
                return .failure(.invalid("no open mini app \(id); mini_apps lists the open ones"))
            }
            app = selected
        } else {
            guard let selected = apps.last(where: { $0.isFront }) ?? apps.last else {
                return .failure(.failed(L10n.miniAppActionsNoneOpen))
            }
            app = selected
        }
        lockdownCategory = app.lockdownCategory
        if let category = lockdownCategory {
            switch LockdownMode.effectiveRule(for: category, scope: .extended) {
            case .allow:
                break
            case .ask:
                if params["_quiet"] as? Bool == true { return .failure(.wouldAsk) }
            case .never:
                return .failure(.lockdown(category.rawValue))
            }
        }
        return .success(app)
    }

    private func controllableMiniApp(_ params: [String: Any]) -> Result<LocalAgentMiniApp, LocalAgentActionError> {
        return miniApp(params).flatMap { app in
            guard app.kind != LocalAgentActionDispatcher.readOnlyMiniAppKind else {
                return .failure(.failed(L10n.miniAppActionsInstantViewReadOnly(app.title)))
            }
            return .success(app)
        }
    }

    private func readOnlyPage(_ app: LocalAgentMiniApp, limit: Int) -> Result<Any, LocalAgentActionError> {
        guard let text = environment.readMiniAppText(app.id, limit: limit) else {
            return .failure(.failed(L10n.miniAppActionsClosedOrLoading(app.title)))
        }
        return .success(["app": app.json, "title": app.title, "page": text, "truncated": text.count >= limit, "note": "Instant View page shown natively by Telegram: text only, nothing to click."])
    }

    private func pageResult(_ app: LocalAgentMiniApp, _ value: Any?) -> Result<Any, LocalAgentActionError> {
        guard let text = value as? String, let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.failed("The mini app didn't answer. It may still be loading."))
        }
        var result = object
        result["app"] = app.json
        return .success(result)
    }

    private func readLimit(_ params: [String: Any]) -> Int {
        return LocalAgentActionDispatcher.int(params["max_chars"], default: 6000, range: 500...20000)
    }

    private func settleDelay(_ params: [String: Any]) -> Int {
        return LocalAgentActionDispatcher.int(params["wait_ms"], default: 700, range: 0...5000)
    }

    func performMiniApps(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "mini_apps":
            guard let apps = environment.miniApps() else {
                return .failure(.failed(L10n.miniAppActionsControlUnavailable))
            }
            return confirmIfNeeded(rule, request(L10n.miniAppActionsSeeWhichMiniAppsAreOpen)).map { () -> Any in
                ["apps": apps.map(\.json), "note": apps.isEmpty ? "Nothing is open. open_in_app opens a mini app from its t.me link." : "mini_app_read shows the page with numbered elements to click or type into."]
            }
        case "mini_app_read":
            return miniApp(params).flatMap { app in
                self.confirmIfNeeded(rule, self.request(L10n.miniAppActionsReadTheMiniApp(app.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if app.kind == LocalAgentActionDispatcher.readOnlyMiniAppKind {
                        return self.readOnlyPage(app, limit: self.readLimit(params))
                    }
                    return self.environment.runInMiniApp(app.id, script: LocalAgentMiniAppScript.read, arguments: ["limit": self.readLimit(params)], pageWorld: false).flatMap { self.pageResult(app, $0) }
                }
            }
        case "mini_app_click":
            return controllableMiniApp(params).flatMap { app in
                let ref = LocalAgentActionDispatcher.optionalInt(params["ref"])
                let text = LocalAgentActionDispatcher.string(params["text"]).flatMap { $0.isEmpty ? nil : $0 }
                let x = (params["x"] as? NSNumber)?.doubleValue
                let y = (params["y"] as? NSNumber)?.doubleValue
                if let problem = LocalAgentActionDispatcher.pointProblem(x, y) {
                    return .failure(.invalid(problem))
                }
                guard ref != nil || text != nil || (x != nil && y != nil) else {
                    return .failure(.invalid("give ref from mini_app_read, text of the element, or x and y"))
                }
                var arguments: [String: Any] = ["ref": ref ?? 0, "text": text ?? "", "limit": self.readLimit(params), "wait": self.settleDelay(params)]
                if let x, let y {
                    arguments["x"] = x
                    arguments["y"] = y
                }
                let canProbe = self.lockdownCategory.map { LockdownMode.effectiveRule(for: $0, scope: .extended) == .allow } ?? true
                let probe: Result<Any?, LocalAgentActionError> = canProbe ? self.environment.runInMiniApp(app.id, script: LocalAgentMiniAppScript.label, arguments: arguments, pageWorld: false) : .success(nil)
                let found = (try? probe.get()).flatMap { ($0 as? String)?.data(using: .utf8) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let label = found?["label"] as? String ?? text ?? ""
                let effective: LocalAgentRule = LocalAgentActionDispatcher.isSensitiveMiniAppLabel(label) ? .confirm : rule
                let what = label.isEmpty ? (x != nil ? "the point \(Int(x ?? 0)),\(Int(y ?? 0))" : "element \(ref ?? 0)") : "“\(label)”"
                return self.confirmIfNeeded(effective, LocalAgentConfirmation(title: L10n.miniAppActionsClickInMiniAppQuestion, text: L10n.miniAppActionsClickConfirmation(what, app.title), actionTitle: L10n.miniAppActionsClick)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.runInMiniApp(app.id, script: LocalAgentMiniAppScript.click, arguments: arguments, pageWorld: false).flatMap { self.pageResult(app, $0) }
                }
            }
        case "mini_app_type":
            return controllableMiniApp(params).flatMap { app in
                let ref = LocalAgentActionDispatcher.optionalInt(params["ref"])
                let label = LocalAgentActionDispatcher.string(params["field"]).flatMap { $0.isEmpty ? nil : $0 }
                guard ref != nil || label != nil else {
                    return .failure(.invalid("give ref of a textbox from mini_app_read, or field with its label"))
                }
                guard let text = params["text"] as? String else {
                    return .failure(.invalid("text is required"))
                }
                let submit = params["submit"] as? Bool ?? false
                let arguments: [String: Any] = ["ref": ref ?? 0, "label": label ?? "", "text": text, "clear": params["clear"] as? Bool ?? true, "submit": submit, "limit": self.readLimit(params), "wait": self.settleDelay(params)]
                let preview = text.count > 80 ? String(text.prefix(79)) + "…" : text
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.miniAppActionsTypeInMiniAppQuestion, text: L10n.miniAppActionsTypeConfirmation(preview, app.title, submit ? L10n.miniAppActionsAndSubmitIt : ""), actionTitle: L10n.miniAppActionsType)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.runInMiniApp(app.id, script: LocalAgentMiniAppScript.type, arguments: arguments, pageWorld: false).flatMap { self.pageResult(app, $0) }
                }
            }
        case "mini_app_scroll":
            return controllableMiniApp(params).flatMap { app in
                let direction = LocalAgentActionDispatcher.string(params["direction"])?.lowercased() ?? "down"
                guard ["down", "up", "top", "bottom"].contains(direction) else {
                    return .failure(.invalid("direction is down, up, top or bottom"))
                }
                let arguments: [String: Any] = ["ref": LocalAgentActionDispatcher.optionalInt(params["ref"]) ?? 0, "direction": direction, "limit": self.readLimit(params), "wait": LocalAgentActionDispatcher.int(params["wait_ms"], default: 300, range: 0...5000)]
                return self.confirmIfNeeded(rule, self.request(L10n.miniAppActionsScrollTheMiniApp(app.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.runInMiniApp(app.id, script: LocalAgentMiniAppScript.scroll, arguments: arguments, pageWorld: false).flatMap { self.pageResult(app, $0) }
                }
            }
        case "mini_app_button":
            return controllableMiniApp(params).flatMap { app in
                let control = LocalAgentActionDispatcher.string(params["button"])?.lowercased() ?? ""
                guard LocalAgentActionDispatcher.miniAppControls.contains(control) else {
                    return .failure(.invalid("button is main, secondary, back, settings or reload"))
                }
                let label: String
                switch control {
                case "main":
                    guard let text = app.mainButton else {
                        return .failure(.failed(L10n.miniAppActionsNoMainButton(app.title)))
                    }
                    label = text
                case "secondary":
                    guard let text = app.secondaryButton else {
                        return .failure(.failed(L10n.miniAppActionsNoSecondaryButton(app.title)))
                    }
                    label = text
                default:
                    label = control
                }
                let effective: LocalAgentRule = LocalAgentActionDispatcher.isSensitiveMiniAppLabel(label) ? .confirm : rule
                return self.confirmIfNeeded(effective, LocalAgentConfirmation(title: L10n.miniAppActionsPressMiniAppButtonQuestion, text: L10n.miniAppActionsPressConfirmation(label, app.title), actionTitle: L10n.miniAppActionsPress)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard self.environment.pressInMiniApp(app.id, control: control) else {
                        return .failure(.failed(L10n.miniAppActionsNoControlButton(app.title, control)))
                    }
                    Thread.sleep(forTimeInterval: Double(self.settleDelay(params) + (control == "reload" ? 1500 : 0)) / 1000)
                    var result: [String: Any] = ["pressed": label]
                    guard self.lockdownCategory.map({ LockdownMode.effectiveRule(for: $0, scope: .extended) != .never }) != false else { return .success(result) }
                    let after = self.environment.runInMiniApp(app.id, script: LocalAgentMiniAppScript.read, arguments: ["limit": self.readLimit(params)], pageWorld: false).flatMap { self.pageResult(app, $0) }
                    if case let .success(page) = after {
                        result["after"] = page
                    }
                    return .success(result)
                }
            }
        case "close_mini_app":
            return miniApp(params).flatMap { app in
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.miniAppActionsCloseMiniAppQuestion, text: L10n.miniAppActionsCloseConfirmation(app.title), actionTitle: L10n.miniAppActionsClose)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard self.environment.pressInMiniApp(app.id, control: "close") else {
                        return .failure(.failed(L10n.miniAppActionsCloseUnavailable(app.title)))
                    }
                    return .success(["closed": app.title, "note": "A mini app that asks before closing shows the user its confirmation first."])
                }
            }
        case "mini_app_script":
            return controllableMiniApp(params).flatMap { app in
                guard let script = LocalAgentActionDispatcher.string(params["script"]), !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return .failure(.invalid("script is required: the body of an async JavaScript function; return a JSON value"))
                }
                let preview = script.count > 300 ? String(script.prefix(299)) + "…" : script
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.miniAppActionsRunCodeInMiniAppQuestion, text: L10n.miniAppActionsRunCodeConfirmation(app.title, preview), actionTitle: L10n.miniAppActionsRun)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.runInMiniApp(app.id, script: LocalAgentMiniAppScript.custom(script), arguments: [:], pageWorld: true).map { value -> Any in
                        let text = value as? String ?? "null"
                        let parsed = text.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0, options: [.fragmentsAllowed]) }
                        if text.count > 20000 {
                            return ["app": app.json, "result": String(text.prefix(20000)), "truncated": true]
                        }
                        return ["app": app.json, "result": parsed ?? text]
                    }
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func miniApps() -> [LocalAgentMiniApp]? {
        guard let list = LocalAgentHooks.shared?.miniApps else {
            return nil
        }
        return onMain { list() }
    }

    func runInMiniApp(_ id: Int, script: String, arguments: [String: Any], pageWorld: Bool) -> Result<Any?, LocalAgentActionError> {
        guard let run = LocalAgentHooks.shared?.runInMiniApp else {
            return .failure(.failed(L10n.miniAppActionsControlUnavailable))
        }
        let signal = Signal<(Any?, String?), NoError> { subscriber in
            self.onMainAsync {
                run(id, script, arguments, pageWorld) { value, error in
                    subscriber.putNext((value, error))
                    subscriber.putCompletion()
                }
            }
            return EmptyDisposable
        }
        guard let (value, error) = wait(signal, timeout: 25) else {
            return .failure(.failed(L10n.miniAppActionsRequestTimedOut))
        }
        if let error {
            return .failure(.failed(error))
        }
        return .success(value)
    }

    func pressInMiniApp(_ id: Int, control: String) -> Bool {
        guard let press = LocalAgentHooks.shared?.pressInMiniApp else {
            return false
        }
        return onMainBool { press(id, control) }
    }

    func readMiniAppText(_ id: Int, limit: Int) -> String? {
        guard let read = LocalAgentHooks.shared?.readMiniAppText else {
            return nil
        }
        return onMain { read(id, limit) }
    }
}
