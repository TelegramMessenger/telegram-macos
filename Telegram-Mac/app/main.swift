import InAppSettings
import AppWiring
import InputDataUI
import ChatListUI
import ImageDecodeXPC
import Cocoa
import LoomAssetHelper
import LoomCompilerXPC
import LoomUI
import DocumentXPC
import ApiCredentials
import FeatureScreensUI
import LockdownMode
import SharedCore
import LocalAnimations
import TelegramMediaResources
import MediaDecodeXPC
import GalleryUI
import GroupCallScreenUI
import HTMLBubbles
import WidgetEngineXPC
import AssistantStudio
#if !APP_STORE
import SettingsUI
import AccountResetSupport
#endif
import PlatformMac
import TelegramTheme

MacPlatform.install()

#if !APP_STORE
LoomDeveloperMCPLaunch.runIfRequested()
#endif

#if DEBUG
let headlessStress = LoomHeadless.enabled && ApiEnvironment.isolatedTestProfile != nil && ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STRESS"] != nil
#else
let headlessStress = false
#endif
if !headlessStress, CGSessionCopyCurrentDictionary() == nil {
    fputs("Telegram can't open its windows here: this process has no access to the Mac's window session, for example inside an agent's sandbox. Open the app with `open -a Telegram`.\n", stderr)
    exit(1)
}

if Bundle.main.bundlePath.isEmpty {
    fputs("Telegram can't start: its app bundle was moved or replaced while it was opening. Open Telegram again.\n", stderr)
    exit(1)
}

#if DEBUG
LaunchTimelineRecorder.shared.start()
#endif

UserDefaults.standard.register(defaults: ["NSViewCanUseGPUAcceleration": false])

if let value = getenv("MallocSpaceEfficient"), String(cString: value) == "1" {
    unsetenv("MallocSpaceEfficient")
    let isTurnedOff = UserDefaults.standard.object(forKey: "CompactMemoryAllocator") as? Bool == false
    let corruptsHeapOnPressureRelief = ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 11
    if isTurnedOff || corruptsHeapOnPressureRelief, let executable = Bundle.main.executablePath {
        execv(executable, CommandLine.unsafeArgv)
    }
}

MediaDecodeClient.shared.prewarm()

#if DEBUG || SAMPLE_ACCOUNT
if ApiEnvironment.isolatedTestProfile != nil, ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STRESS"] != nil,
   let root = ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STRESS_ROOT"] {
    ApiEnvironment.ownFolder = URL(fileURLWithPath: root, isDirectory: true)
}
#endif
SharedCore.initializeOpenSSL()
#if DEBUG
ApiEnvironment.removeFreshLoginFolders()
if let profile = ApiEnvironment.isolatedTestProfile, let defaults = UserDefaults(suiteName: "ru.keepcoder.Telegram.isolated." + profile) {
    let standard: @convention(block) (AnyObject) -> UserDefaults = { _ in defaults }
    if let method = class_getClassMethod(UserDefaults.self, #selector(getter: UserDefaults.standard)) {
        method_setImplementation(method, imp_implementationWithBlock(standard))
    }
}
if let root = ApiEnvironment.containerURL?.path {
    DeveloperFreshLogin.prepareAccounts(rootPath: root)
}
#endif
if let folder = ApiEnvironment.containerURL { DeviceSettings.prepareWindow(in: folder) }
if LockdownMode.restrictImageFormats() { ImageDecodeImageIOPolicy.restrictFormats() }

if let groupURL = ApiEnvironment.legacyContainerURL {
    armCrashMarker(folder: groupURL.appendingPathComponent(ApiEnvironment.prefix).path)
}

LoomView.scrollInverted = { System.isScrollInverted }
LoomAgentDocs.install()
LoomCompilerClient.install()
IsolatedLoomAssets.install()
#if DEBUG
LoomDebugEditor.installLiveReload()
#endif

let hookInstallers: [() -> Void] = [
    installModalChrome,
    { TelegramThemeHooks.platformImage = PlatformImage.init },
    { InputDataUIHooks.install(mainWindow: { mainWindow }, loomEnvironment: telegramLoomEnvironment, globalLinkExecutor: { globalLinkExecutor }) },
    LoomTooltip.install,
    installLoomScreens,
    installLoomUpdates,
    installAppActions,
    installLocalAgentHooks,
    installPasscodeUIHooks,
    installAppLinks,
    installLottieRenderHooks,
    {
        DispatchQueue.global(qos: .userInitiated).async {
            ImageDecodeClient.shared.prewarm()
        }
    },
    installCallUIHooks,
    installStarsUIHooks,
    AppHooks.installMediaRecorder,
    installSettingsUIHooks,
    installKeyboardShortcuts,
    {
        WidgetEngineXPC.install()
        HTMLWidgetSnapshot.previewHostFactory = { WidgetEngineXPC.makePreviewHost(html: $0, theme: $1, width: $2, options: $3, renderer: $4) }
    },
    installChatUIHooks,
    installEntertainment,
    {
        GroupCallScreenUIHooks.updateCurrentGroupCallValue = { [update = GroupCallScreenUIHooks.updateCurrentGroupCallValue] sharedContext, value in
            update(sharedContext, value)
            observeAIAssistantGroupCall(value)
        }
    },
    installChatListActions,
    AppHooks.installProfile,
    installAIAssistantHooks,
    installLoomEngines,
    installInterfaceDirection,
    installLoomAgentScreens,
    installLoomStoreHooks,
    LoomEditorTools.install
]
setenv("TG_RUST_UI", "1", 0)
hookInstallers.forEach { $0() }
#if DEBUG
LaunchTimeline.mark("main.hooksInstalled")
GalleryHooks.openLoomSource = LoomDebugEditor.open(source:fileName:)
DispatchQueue.main.async { LoomDebugEditor.install(); DevInspector.install(); Mockups.install() }
#endif

LocalBundleResources.install(RemoteAnimations.shared)

DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
    DocumentClient.shared.prewarm()
    DocumentClient.fast.prewarm()
}

LaunchTimeline.mark("main.applicationMain")
_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
