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
    for name in ["LocalAgentPermissions.swift", "AIAgentAccess.swift", "LocalAgentPasscodeGate.swift"]:
        shutil.copy(source / name, package / "Sources" / name)
    models = (source / "LocalAgentModels.swift").read_text()
    (package / "Sources/LocalAgentChat.swift").write_text(models[:models.index("public enum LocalAgentDayEdge")])
    miniapp = (source / "Areas/MiniAppActions.swift").read_text()
    miniapp = miniapp[:miniapp.index("extension TelegramAgentEnvironment")].replace("import SwiftSignalKit\n", "").replace("import Localization\n", "")
    (package / "Sources/MiniAppActions.swift").write_text(miniapp)
    shutil.copy(source / "Areas/MiniAppScript.swift", package / "Sources")
    (package / "Sources/Strings.swift").write_text((source / "Strings+LocalAgent.swift").read_text().replace("import Localization\n", ""))
    params = (source / "LocalAgentActionDispatcher+Params.swift").read_text()
    actions = (source / "LocalAgentActions.swift").read_text()
    environment = (root / "tools/agent-harness/Packages/LocalAgent/Tests/LocalAgentTests/FakeEnvironment.swift").read_text()
    adapter = r'''import Foundation
import LockdownMode
enum Localization {
    struct PluralHashes { init(zeroHolder: UInt64, zero: UInt64, one: UInt64, two: UInt64, few: UInt64, many: UInt64, other: UInt64) {} }
    static func translate(key: String, hash: UInt64, _ arguments: [Any] = []) -> String { ([key] + arguments.map { "\($0)" }).joined(separator: " ") }
    static func translate(key: String, pluralHashes: PluralHashes, _ arguments: [Any] = []) -> String { ([key] + arguments.map { "\($0)" }).joined(separator: " ") }
}
public enum AIAssistantRecord { public struct IncomingFile: Equatable {} }
enum LocalAgentClient { static let isSandboxed = false; static let appGroup = ""; static let harnessHomeOverride: String? = nil }
enum LocalAgentUIControl { static func beginWaiting() {}; static func endWaiting() {} }
final class FakeEnvironment: LocalAgentMiniAppsEnvironment {
    var onConfirm: (() -> Void)?
    var approve = true
    var confirmations: [LocalAgentConfirmation] = []
'''
    fixture = environment[environment.index("    var miniAppPages:"):environment.index("    var onRecentChats")] + "    var unanswered = false\n    var defers = false\n"
    adapter += fixture + block(environment, "    func confirm(") + "\n}\n"
    adapter += block(models, "public struct LocalAgentConfirmation") + "\n"
    adapter += block(actions, "public enum LocalAgentActionError") + "\n"
    adapter += block(params, "final class LocalAgentDraftApproval") + "\n"
    always = (source / "LocalAgentAlwaysAllow.swift").read_text()
    deferred = (source / "LocalAgentDeferredApproval.swift").read_text()
    pending = (source / "LocalAgentPendingConfirmation.swift").read_text()
    for text, marker in [(always, "public struct LocalAgentAlwaysRule"), (always, "public enum LocalAgentOneTime"), (always, "public final class LocalAgentAlwaysOffer"), (deferred, "public enum LocalAgentApprovalWindow"), (deferred, "public struct LocalAgentDeferredCall"), (deferred, "public struct LocalAgentApprovalFingerprint"), (deferred, "public struct LocalAgentAwaitingApproval")]:
        adapter += block(text, marker) + "\n"
    adapter += "public final class LocalAgentAlwaysAllow { public static let shared = LocalAgentAlwaysAllow(); public func grant(_ scope: LocalAgentAlwaysOffer.Scope, account: Int64? = nil) {} }\n"
    adapter += "public final class LocalAgentPendingConfirmation {\n" + block(pending, "    public enum Outcome") + "\n}\n"
    adapter += r'''
final class LocalAgentActionDispatcher {
    let environment: FakeEnvironment
    let permissions: () -> LocalAgentPermissions
    var lockdownCategory: LockdownMode.Category?
    var isAuthorized = true
    var approval: LocalAgentDraftApproval?
    var chatKey: String?
    var currentCall: (action: String, params: [String: Any])?
    var callerAgent: Int?
    var fromHook = false
    func preparedForAlways(_ confirmation: LocalAgentConfirmation) -> (skip: Bool, confirmation: LocalAgentConfirmation) { (false, confirmation) }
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
    for line in actions.splitlines():
        if line.lstrip().startswith(("public static let foregroundActions", "static let approveAction")):
            adapter += line + "\n"
    for marker in ["    func request(", "    func confirmIfNeeded(", "    static func optionalInt(", "    static func string(", "    static func int(", "    static func pointProblem("]:
        adapter += block(params, marker).replace(" ?? (environment as? TelegramAgentEnvironment).map { String($0.context.peerId.toInt64()) }", "") + "\n"
    adapter += "}\n"
    (package / "Sources/DispatcherAdapters.swift").write_text(adapter)
    catalog = json.loads((source / "Resources/telegram-tools.json").read_text())
    tools = catalog if isinstance(catalog, list) else catalog["tools"]
    rules = ",\n".join(f'{json.dumps(tool["name"])}: .{tool["rule"]}' for tool in tools)
    (package / "Sources/Catalog.swift").write_text("enum LocalAgentCatalog { static let defaultRules: [String: LocalAgentRule] = [" + rules + "] }\n")
    for name in ["LockdownAssistantRuleTests.swift", "LockdownMiniAppDispatchTests.swift"]:
        shutil.copy(root / "tools/agent-harness/Packages/LocalAgent/Tests/LocalAgentTests" / name, package / "Tests")
    (package / "Tests/LocalAgentTestCase.swift").write_text("import XCTest\nclass LocalAgentTestCase: XCTestCase {}\n")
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
enum NavigationStrings {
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
    navigation += block(website, "    func navigate(_ command: String, target: Value)").replace(" L.", " NavigationStrings.") + "\n"
    navigation += "}\n"
    (package / "Sources/BrowserNavigation.swift").write_text(navigation)
    shutil.copy(Path(__file__).with_name("BrowserNavigationTests.swift"), package / "Tests")
    env = dict(os.environ)
    env["CLANG_MODULE_CACHE_PATH"] = str(package / "ModuleCache")
    env["SWIFTPM_MODULECACHE_OVERRIDE"] = str(package / "ModuleCache")
    subprocess.run(["swift", "test", "--package-path", str(package), "--disable-sandbox", "--jobs", "4"], env=env, check=True)
