import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def block(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


root = Path(__file__).resolve().parents[3]
source = root / "tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent"
with tempfile.TemporaryDirectory(prefix="lockdown-categories-") as temporary:
    package = Path(temporary)
    (package / "Sources").mkdir()
    (package / "Tests").mkdir()
    lockdown = root / "packages/LockdownMode"
    (package / "Package.swift").write_text(f'''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "LockdownCategories", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{lockdown}")], targets: [.target(name: "LocalAgent", dependencies: [.product(name: "LockdownMode", package: "LockdownMode")], path: "Sources"), .testTarget(name: "LocalAgentTests", dependencies: ["LocalAgent", .product(name: "LockdownMode", package: "LockdownMode")], path: "Tests")])
''')
    for name in ["LocalAgentPermissions.swift", "AIAgentAccess.swift"]:
        shutil.copy(source / name, package / "Sources" / name)
    models = (source / "LocalAgentModels.swift").read_text()
    (package / "Sources/LocalAgentChat.swift").write_text(models[:models.index("public enum LocalAgentDayEdge")])
    miniapp = (source / "Areas/MiniAppActions.swift").read_text()
    miniapp = miniapp[:miniapp.index("extension TelegramAgentEnvironment")].replace("import SwiftSignalKit\n", "").replace("import Localization\n", "")
    (package / "Sources/MiniAppActions.swift").write_text(miniapp)
    shutil.copy(source / "Areas/MiniAppScript.swift", package / "Sources")
    params = (source / "LocalAgentActionDispatcher+Params.swift").read_text()
    actions = (source / "LocalAgentActions.swift").read_text()
    environment = (root / "tools/agent-harness/Packages/LocalAgent/Tests/LocalAgentTests/FakeEnvironment.swift").read_text()
    adapter = r'''import Foundation
import LockdownMode
enum L10n {
    static let miniAppActionsControlUnavailable = "unavailable"
    static let miniAppActionsNoneOpen = "none"
    static let miniAppActionsSeeWhichMiniAppsAreOpen = "list"
    static let miniAppActionsClickInMiniAppQuestion = "click?"
    static let miniAppActionsClick = "click"
    static let miniAppActionsTypeInMiniAppQuestion = "type?"
    static let miniAppActionsAndSubmitIt = " and submit"
    static let miniAppActionsType = "type"
    static let miniAppActionsPressMiniAppButtonQuestion = "press?"
    static let miniAppActionsPress = "press"
    static let miniAppActionsCloseMiniAppQuestion = "close?"
    static let miniAppActionsClose = "close"
    static let miniAppActionsRunCodeInMiniAppQuestion = "run?"
    static let miniAppActionsRun = "run"
    static let localAgentActionDispatcherParamsAgentRequest = "request"
    static let localAgentActionDispatcherParamsAllow = "allow"
    static func miniAppActionsInstantViewReadOnly(_ title: String) -> String { title }
    static func miniAppActionsClosedOrLoading(_ title: String) -> String { title }
    static func miniAppActionsReadTheMiniApp(_ title: String) -> String { title }
    static func miniAppActionsClickConfirmation(_ what: String, _ title: String) -> String { "\(what) \(title)" }
    static func miniAppActionsTypeConfirmation(_ preview: String, _ title: String, _ submit: String) -> String { "\(preview) \(title)\(submit)" }
    static func miniAppActionsScrollTheMiniApp(_ title: String) -> String { title }
    static func miniAppActionsNoMainButton(_ title: String) -> String { title }
    static func miniAppActionsNoSecondaryButton(_ title: String) -> String { title }
    static func miniAppActionsPressConfirmation(_ label: String, _ title: String) -> String { "\(label) \(title)" }
    static func miniAppActionsNoControlButton(_ title: String, _ control: String) -> String { "\(title) \(control)" }
    static func miniAppActionsCloseConfirmation(_ title: String) -> String { title }
    static func miniAppActionsCloseUnavailable(_ title: String) -> String { title }
    static func miniAppActionsRunCodeConfirmation(_ title: String, _ preview: String) -> String { "\(title) \(preview)" }
    static func localAgentActionDispatcherParams(_ what: String) -> String { what }
}
struct LocalAgentStrings {
    let localAgentActionsTheUserTurnedOffTelegramActionsForTheAgent = "disabled"
    let localAgentActionsTelegramIsLockedUnlockTelegramAndMakeANew = "locked"
    let localAgentActionsTheUserDeclinedThisRequest = "declined"
    let localAgentActionsThisNeedsTheUserSConfirmationAndThisRequest = "would ask"
    func localAgentActionsNotAllowedByTheUserSTelegramPermissions(_ action: String) -> String { action }
    func localAgentActionsLockdownActionDisabled(_ action: String) -> String { action }
    func localAgentActionsIsNeverAvailableToTheAgentSecretChatsAnd(_ title: String) -> String { title }
    func localAgentActionsTheUserBlockedTheAgentFrom(_ title: String) -> String { title }
    func localAgentActionsNoChatMatches(_ reference: String) -> String { reference }
}
func strings() -> LocalAgentStrings { LocalAgentStrings() }
public enum AIAssistantRecord { public struct IncomingFile: Equatable {} }
enum LocalAgentClient { static let isSandboxed = false; static let appGroup = ""; static let harnessHomeOverride: String? = nil }
enum LocalAgentUIControl { static func beginWaiting() {}; static func endWaiting() {} }
final class FakeEnvironment: LocalAgentMiniAppsEnvironment {
    var onConfirm: (() -> Void)?
    var approve = true
    var confirmations: [LocalAgentConfirmation] = []
'''
    fixture = environment[environment.index("    var miniAppPages:"):environment.index("    var passcodeGate")]
    adapter += fixture + block(environment, "    func confirm(") + "\n}\n"
    adapter += block(models, "public struct LocalAgentConfirmation") + "\n"
    adapter += block(actions, "public enum LocalAgentActionError") + "\n"
    adapter += block(params, "final class LocalAgentDraftApproval") + "\n"
    adapter += r'''
final class LocalAgentActionDispatcher {
    let environment: FakeEnvironment
    let permissions: () -> LocalAgentPermissions
    var lockdownCategory: LockdownMode.Category?
    var isAuthorized = true
    var approval: LocalAgentDraftApproval?
    init(environment: FakeEnvironment, permissions: @escaping () -> LocalAgentPermissions) { self.environment = environment; self.permissions = permissions }
    func perform(action: String, params: [String: Any]) -> Result<Any, LocalAgentActionError> {
        let permissions = permissions()
        let rule = permissions.rule(for: action)
        lockdownCategory = LocalAgentPermissions.lockdownCategory(for: action, params: params)
        defer { lockdownCategory = nil }
        guard rule != .deny else { return .failure(.notAllowed(action)) }
        if rule == .confirm, params["_quiet"] as? Bool == true { return .failure(.wouldAsk) }
        return performMiniApps(action: action, params: params, rule: rule, permissions: permissions) ?? .failure(.invalid(action))
    }
    static let pointLimit: Double = 100_000
'''
    for marker in ["    func request(", "    func confirmIfNeeded(", "    static func optionalInt(", "    static func string(", "    static func int(", "    static func pointProblem("]:
        adapter += block(params, marker) + "\n"
    adapter += "}\n"
    (package / "Sources/DispatcherAdapters.swift").write_text(adapter)
    catalog = json.loads((source / "Resources/telegram-tools.json").read_text())
    tools = catalog if isinstance(catalog, list) else catalog["tools"]
    rules = ",\n".join(f'{json.dumps(tool["name"])}: .{tool["rule"]}' for tool in tools)
    (package / "Sources/Catalog.swift").write_text("enum LocalAgentCatalog { static let defaultRules: [String: LocalAgentRule] = [" + rules + "] }\n")
    for name in ["LockdownAssistantRuleTests.swift", "LockdownMiniAppDispatchTests.swift"]:
        shutil.copy(root / "tools/agent-harness/Packages/LocalAgent/Tests/LocalAgentTests" / name, package / "Tests")
    website = (root / "packages/WebAppUI/Sources/WebAppUI/WebsitePage.swift").read_text()
    navigation = r'''import Foundation
import LockdownMode
struct Window {}
struct NavigationContext { let window = Window() }
struct Value {
    let asInt: Int?
    let asString: String?
    static func int(_ value: Int) -> Value { Value(asInt: value, asString: nil) }
    static func string(_ value: String) -> Value { Value(asInt: nil, asString: value) }
    static let null = Value(asInt: nil, asString: nil)
}
struct PlatformWebRequest {
    let url: URL
    init(_ url: URL) { self.url = url }
}
final class NavigationWebView {
    var actions: [String] = []
    func reload() { actions.append("reload") }
    func stopLoading() { actions.append("stop") }
    func goBack() { actions.append("back") }
    func goForward() { actions.append("forward") }
    func go(to item: String) { actions.append(item) }
    func load(_ request: PlatformWebRequest) { actions.append(request.url.absoluteString) }
}
struct BrowserHooks {
    static let shared = BrowserHooks()
    func explicitUrl(_ value: String) -> String { value }
}
enum L {
    enum inApp {
        static let linksOpenLinkTitle = "Open Link"
        static let linksOpenLink = "Open"
    }
    enum lockdown {
        static let blockedLinks = "Blocked"
    }
}
enum NavigationPrompts { static var confirmations = 0; static var blocked = 0 }
func confirmLockdownCategory(for window: Window, category: LockdownMode.Category, scope: LockdownMode.Scope, title: String, information: String, action: String, blockedInformation: String, useLoomCaption: Bool = false, completion: @escaping (Bool) -> Void) {
    LockdownMode.authorize(category, scope: scope, confirm: { answer in
        NavigationPrompts.confirmations += 1
        answer(true)
    }, blocked: { NavigationPrompts.blocked += 1 }, completion: completion)
}
final class BrowserNavigationHarness {
    let webView = NavigationWebView()
    let context = NavigationContext()
    var window: Window?
    var backList: [String] = []
    var forwardList: [String] = []
'''
    navigation += block(website, "    func navigate(_ command: String, target: Value)") + "\n"
    navigation += "}\n"
    (package / "Sources/BrowserNavigation.swift").write_text(navigation)
    shutil.copy(Path(__file__).with_name("BrowserNavigationTests.swift"), package / "Tests")
    env = dict(os.environ)
    env["CLANG_MODULE_CACHE_PATH"] = str(package / "ModuleCache")
    env["SWIFTPM_MODULECACHE_OVERRIDE"] = str(package / "ModuleCache")
    subprocess.run(["swift", "test", "--package-path", str(package), "--disable-sandbox", "--jobs", "4"], env=env, check=True)
