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
source = root / "packages/LocalAgent/Sources/LocalAgent"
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
    miniapp = miniapp[:miniapp.index("extension TelegramAgentEnvironment")].replace("import SwiftSignalKit\n", "")
    (package / "Sources/MiniAppActions.swift").write_text(miniapp)
    shutil.copy(source / "Areas/MiniAppScript.swift", package / "Sources")
    params = (source / "LocalAgentActionDispatcher+Params.swift").read_text()
    actions = (source / "LocalAgentActions.swift").read_text()
    environment = (root / "packages/LocalAgent/Tests/LocalAgentTests/FakeEnvironment.swift").read_text()
    adapter = r'''import Foundation
import LockdownMode
public enum AIAssistantRecord { public struct IncomingFile: Equatable {} }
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
'''
    for marker in ["    func request(", "    func confirmIfNeeded(", "    static func optionalInt(", "    static func string(", "    static func int("]:
        adapter += block(params, marker) + "\n"
    adapter += "}\n"
    (package / "Sources/DispatcherAdapters.swift").write_text(adapter)
    catalog = json.loads((source / "Resources/telegram-tools.json").read_text())
    tools = catalog if isinstance(catalog, list) else catalog["tools"]
    rules = ",\n".join(f'{json.dumps(tool["name"])}: .{tool["rule"]}' for tool in tools)
    (package / "Sources/Catalog.swift").write_text("enum LocalAgentCatalog { static let defaultRules: [String: LocalAgentRule] = [" + rules + "] }\n")
    for name in ["LockdownAssistantRuleTests.swift", "LockdownMiniAppDispatchTests.swift"]:
        shutil.copy(root / "packages/LocalAgent/Tests/LocalAgentTests" / name, package / "Tests")
    website = (root / "packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift").read_text()
    navigation = r'''import Foundation
import LockdownMode
struct Window {}
struct NavigationContext { let window = Window() }
struct BrowserContentState { struct HistoryItem { let webItem: String? } }
final class NavigationWebView {
    var actions: [String] = []
    func reload() { actions.append("reload") }
    func goBack() { actions.append("back") }
    func goForward() { actions.append("forward") }
    func go(to item: String) { actions.append(item) }
    func load(_ request: URLRequest) { actions.append(request.url!.absoluteString) }
}
func explicitUrl(_ value: String) -> String { value }
enum NavigationPrompts { static var confirmations = 0; static var blocked = 0 }
func confirmLockdownCategory(for window: Window, category: LockdownMode.Category, scope: LockdownMode.Scope, title: String, information: String, action: String, blockedInformation: String, completion: @escaping (Bool) -> Void) {
    LockdownMode.authorize(category, scope: scope, confirm: { answer in
        NavigationPrompts.confirmations += 1
        answer(true)
    }, blocked: { NavigationPrompts.blocked += 1 }, completion: completion)
}
final class BrowserNavigationHarness {
    let webView = NavigationWebView()
    let context = NavigationContext()
    var window: Window?
'''
    for marker in ["    private func performNavigation(", "    public func reload()", "    public func navigateBack()", "    public func navigateForward()", "    public func navigateTo(historyItem:", "    public func navigateTo(address:"]:
        navigation += block(website, marker) + "\n"
    navigation += "}\n"
    (package / "Sources/BrowserNavigation.swift").write_text(navigation)
    shutil.copy(Path(__file__).with_name("BrowserNavigationTests.swift"), package / "Tests")
    settings = (root / "packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantSettingsController.swift").read_text()
    provider_link = block(settings, "    }, openLink: { link in")
    provider = r'''import Foundation
final class NSWorkspace {
    static let shared = NSWorkspace()
    var opened: [URL] = []
    func open(_ url: URL) { opened.append(url) }
}
func openProviderLink(_ link: String) {
    let context = NavigationContext()
    let openLink: (String) -> Void = '''
    provider += provider_link[provider_link.index("{"):] + "\n    openLink(link)\n}\n"
    (package / "Sources/ProviderLink.swift").write_text(provider)
    shutil.copy(Path(__file__).with_name("ProviderLinkTests.swift"), package / "Tests")
    env = dict(os.environ)
    env["CLANG_MODULE_CACHE_PATH"] = str(package / "ModuleCache")
    env["SWIFTPM_MODULECACHE_OVERRIDE"] = str(package / "ModuleCache")
    subprocess.run(["swift", "test", "--package-path", str(package), "--disable-sandbox", "--jobs", "4"], env=env, check=True)
