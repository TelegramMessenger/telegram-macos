from pathlib import Path
import os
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
navigation = (root / "packages/TelegramMediaUtils/Sources/TelegramMediaUtils/LockdownChatConfirmation.swift").read_text()
delegate = (root / "Telegram-Mac/app/AppDelegate.swift").read_text()
authorization = (root / "packages/AlertsUI/Sources/AlertsUI/LockdownCategoryAuthorization.swift").read_text()
chat_list_hooks = (root / "Telegram-Mac/packages-integration/hooks/ChatListUIHooksInstall.swift").read_text()
new_window = block(chat_list_hooks, "openPeerInNewWindow: {").removeprefix("openPeerInNewWindow: { context, peerId in").removesuffix("}")
launch_start = delegate.index('                    confirmLockdownCategory(for: context.window, category: .miniApps, scope: .extended, title: "Open Game?"')
launch = block(delegate[launch_start:], "confirmLockdownCategory(")
adapters = r'''import Foundation
typealias PeerId = Int
final class Window {}
struct ChatLocation { let peerId: Int; static func peer(_ id: Int) -> Self { .init(peerId: id) } }
class ChatController { let chatLocation: ChatLocation; init(_ id: Int) { chatLocation = .peer(id) } }
final class Navigation {
    var controllers: [ChatController] = []
    var pushes = 0
    func enumerateControllers(_ visit: (ChatController, Int) -> Bool) {
        for (index, controller) in controllers.enumerated() { if visit(controller, index) { break } }
    }
    func push(_ controller: ChatAdditionController, _ animated: Bool) { pushes += 1 }
}
final class Bindings { let navigation = Navigation(); func rootNavigation() -> Navigation { navigation } }
class Peer {}
final class TelegramUser: Peer { var firstName = "Tester" }
protocol AccountContextProtocol {}
final class SharedContext {
    var opened = 0
    func openPeerInNewWindow(peerId: Int, parent: AccountContext) { opened += 1 }
}
final class AccountContext: AccountContextProtocol { let bindings = Bindings(); let window = Window(); let peerId = 1; let myPeer: Peer? = nil; let sharedContext = SharedContext(); var concrete: AccountContext { self } }
enum Mode { case customChatContents(contents: HTMLDemoChatContents) }
final class ChatAdditionController {
    init(context: AccountContext, chatLocation: ChatLocation, mode: Mode) {}
}
final class HTMLDemoChatContents {
    static let instance = HTMLDemoChatContents()
    var openExternalLink: ((String) -> Void)?
    var games = 0
    static func reusing(chat: Int, accountPeerId: Int, accountName: String) -> HTMLDemoChatContents { instance }
    func openGameLink(_ link: String) { games += 1 }
}
final class NSWorkspace {
    static let shared = NSWorkspace()
    var opened = 0
    func open(_ url: URL) { opened += 1 }
}
enum Spy { static var prompts = 0; static var blocked = 0; static var lookups = 0 }
func confirmLockdownAction(for window: Window, title: String, information: String, action: String, completion: @escaping (Bool) -> Void) { Spy.prompts += 1; completion(true) }
func alert(for window: Window, info: String) { Spy.blocked += 1 }
func confirmLockdownChat(context: any AccountContextProtocol, peerId: Int, scope: LockdownMode.Scope = .baseline, open: @escaping () -> Void) {
    Spy.lookups += 1
    LockdownMode.authorize(.nonContactChats, scope: scope, confirm: { answer in Spy.prompts += 1; answer(true) }, blocked: { Spy.blocked += 1 }) { allowed in if allowed { open() } }
}
'''
adapters += block(authorization, "public func confirmLockdownCategory(").replace("public func", "func") + "\n"
adapters += block(navigation, "public enum LockdownChatNavigationHooks").replace("public ", "") + "\n"
adapters += block(navigation, "public func confirmLockdownChatNavigation(").replace("public func", "func") + "\n"
adapters += "func openPeerInNewWindow(_ context: AccountContext, peerId: Int) {\n" + new_window + "\n}\n"
adapters += 'func launchGame(_ context: AccountContext) { let gameLink = "https://example.com/game"; let chat = 0\n' + launch + "\n}\n"
tests = r'''import Foundation
let suite = "LockdownNavigation-\(UUID().uuidString)"
LockdownMode.defaults = UserDefaults(suiteName: suite)!
defer { LockdownMode.defaults.removePersistentDomain(forName: suite) }
var checks = 0
func check(_ value: @autoclosure () -> Bool) { checks += 1; precondition(value()) }
let context = AccountContext()
LockdownChatNavigationHooks.isOpen = { context, peerId in
    (context as? AccountContext)?.bindings.navigation.controllers.contains { $0.chatLocation.peerId == peerId } == true
}
LockdownMode.isEnabled = true
launchGame(context)
check(context.bindings.navigation.pushes == 1)
check(Spy.prompts == 0)
check(Spy.blocked == 0)
HTMLDemoChatContents.instance.openExternalLink?("https://example.com")
check(NSWorkspace.shared.opened == 1)
check(Spy.prompts == 0)
LockdownMode.setRule(.never, for: .miniApps)
launchGame(context)
check(context.bindings.navigation.pushes == 1)
check(Spy.blocked == 1)
check(Spy.prompts <= 1)
LockdownMode.isEnabled = false
launchGame(context)
check(context.bindings.navigation.pushes == 2)
check(Spy.prompts == 0)
LockdownMode.isEnabled = true
LockdownMode.setRule(.never, for: .links)
HTMLDemoChatContents.instance.openExternalLink?("https://example.com")
check(NSWorkspace.shared.opened == 1)
LockdownMode.isEnabled = false
HTMLDemoChatContents.instance.openExternalLink?("https://example.com")
check(NSWorkspace.shared.opened == 2)
var navigated = 0
LockdownMode.isEnabled = true
LockdownMode.setRule(.never, for: .nonContactChats)
context.bindings.navigation.controllers = [ChatController(2)]
confirmLockdownChatNavigation(context: context, peerId: 2) { navigated += 1 }
check(navigated == 1)
check(Spy.lookups == 0)
confirmLockdownChatNavigation(context: context, peerId: 3) { navigated += 1 }
check(navigated == 1)
check(Spy.lookups == 1)
LockdownMode.setRule(.ask, for: .nonContactChats)
confirmLockdownChatNavigation(context: context, peerId: 3) { navigated += 1 }
check(navigated == 2)
check(Spy.prompts == 0)
LockdownMode.defaults.removePersistentDomain(forName: suite)
LockdownMode.isEnabled = true
context.bindings.navigation.controllers = [ChatController(3)]
let previousLookups = Spy.lookups
openPeerInNewWindow(context, peerId: 3)
check(context.sharedContext.opened == 1)
check(Spy.prompts == 1)
check(Spy.lookups == previousLookups + 1)
let previousBlocks = Spy.blocked
LockdownMode.setRule(.never, for: .nonContactChats)
openPeerInNewWindow(context, peerId: 3)
check(context.sharedContext.opened == 1)
check(Spy.blocked == previousBlocks + 1)
LockdownMode.setRule(.allow, for: .nonContactChats)
openPeerInNewWindow(context, peerId: 3)
check(context.sharedContext.opened == 2)
check(Spy.prompts == 1)
LockdownMode.setRule(.never, for: .nonContactChats)
LockdownMode.isEnabled = false
openPeerInNewWindow(context, peerId: 3)
check(context.sharedContext.opened == 3)
check(Spy.blocked == previousBlocks + 1)
check(Spy.prompts == 1)
print("\(checks) navigation and single-action checks passed")
'''
with tempfile.TemporaryDirectory(prefix="lockdown-navigation-") as temporary:
    temporary = Path(temporary)
    (temporary / "Adapters.swift").write_text(adapters)
    (temporary / "main.swift").write_text(tests)
    env = dict(os.environ)
    env["TMPDIR"] = str(temporary)
    env["CLANG_MODULE_CACHE_PATH"] = str(temporary / "ModuleCache")
    subprocess.run(["swiftc", str(root / "packages/LockdownMode/Sources/LockdownMode/LockdownMode.swift"), str(temporary / "Adapters.swift"), str(temporary / "main.swift"), "-o", str(temporary / "tests")], env=env, check=True)
    subprocess.run([str(temporary / "tests")], env=env, check=True)

with tempfile.TemporaryDirectory(prefix="lockdown-secret-chat-") as temporary:
    temporary = Path(temporary)
    profile = (root / "packages/PeerInfoUI/Sources/PeerInfoUI/UserInfoEntries.swift").read_text()
    fixture = Path(__file__).with_name("SecretChatTests.swift.in").read_text()
    fixture = fixture.replace("__LOCKDOWN__", (root / "packages/LockdownMode/Sources/LockdownMode/LockdownMode.swift").read_text())
    fixture = fixture.replace("__START_SECRET_CHAT__", block(profile, "    func startSecretChat()"))
    for token, name, selection in [
        ("ANIMATED", "MediaAnimatedStickerView", "var playPolicy: LottiePlayPolicy ="),
        ("DICE", "ChatDiceContentView", "playPolicy = self.chatLoopAnimated"),
        ("SLOTS", "SlotsMediaContentView", "spinPolicy = chatLoopAnimated"),
    ]:
        animation = (root / f"packages/ChatUI/Sources/ChatUI/{name}.swift").read_text()
        fixture = fixture.replace(f"__{token}_LOOP_PROPERTY__", block(animation, "    public var chatLoopAnimated:"))
        line = next(line for line in animation.splitlines() if selection in line)
        fixture = fixture.replace(f"__{token}_LOOP_SELECTION__", line)
    dependency = os.environ.get("SSIGNALKIT_PATH", "/Users/renoir/projects/Telegram/tm-sharedcore/submodules/telegram-ios/submodules/SSignalKit")
    (temporary / "Package.swift").write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "SecretChatLockdown", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "' + dependency + '")], targets: [.testTarget(name: "SecretChatTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (temporary / "Tests").mkdir()
    (temporary / "Tests/SecretChatTests.swift").write_text(fixture)
    env = dict(os.environ)
    env["TMPDIR"] = str(temporary)
    env["CLANG_MODULE_CACHE_PATH"] = str(temporary / "ModuleCache")
    env["SWIFTPM_MODULECACHE_OVERRIDE"] = str(temporary / "ModuleCache")
    subprocess.run(["swift", "test", "--package-path", str(temporary), "--disable-sandbox", "--jobs", "4"], env=env, check=True)

with tempfile.TemporaryDirectory(prefix="lockdown-gallery-save-") as temporary:
    temporary = Path(temporary)
    gallery = (root / "packages/GalleryUI/Sources/GalleryUI/GalleryViewer.swift").read_text()
    fixture = Path(__file__).with_name("GallerySaveTests.swift.in").read_text()
    fixture = fixture.replace("__LOCKDOWN__", (root / "packages/LockdownMode/Sources/LockdownMode/LockdownMode.swift").read_text())
    fixture = fixture.replace("__SAVE_AS__", block(gallery, "    public func saveAs("))
    fixture = fixture.replace("__SAVE_AUTHORIZED_MEDIA__", block(gallery, "    private func saveAuthorizedMedia("))
    dependency = os.environ.get("SSIGNALKIT_PATH", "/Users/renoir/projects/Telegram/tm-sharedcore/submodules/telegram-ios/submodules/SSignalKit")
    (temporary / "Package.swift").write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "GallerySaveLockdown", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "' + dependency + '")], targets: [.testTarget(name: "GallerySaveTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (temporary / "Tests").mkdir()
    (temporary / "Tests/GallerySaveTests.swift").write_text(fixture)
    env = dict(os.environ)
    env["TMPDIR"] = str(temporary)
    env["CLANG_MODULE_CACHE_PATH"] = str(temporary / "ModuleCache")
    env["SWIFTPM_MODULECACHE_OVERRIDE"] = str(temporary / "ModuleCache")
    subprocess.run(["swift", "test", "--package-path", str(temporary), "--disable-sandbox", "--jobs", "4"], env=env, check=True)
