import AppWiring
import InputDataUI
import FeatureNavigation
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
import MediaRecorder
import AssistantStudio
#if !APP_STORE
import SettingsUI
import AccountResetSupport
#endif
import PlatformMac

MacPlatform.install()

#if !APP_STORE
LoomDeveloperMCPLaunch.runIfRequested()
#endif

if CGSessionCopyCurrentDictionary() == nil {
    fputs("Telegram can't open its windows here: this process has no access to the Mac's window session, for example inside an agent's sandbox. Open the app with `open -a Telegram`.\n", stderr)
    exit(1)
}

if Bundle.main.bundlePath.isEmpty {
    fputs("Telegram can't start: its app bundle was moved or replaced while it was opening. Open Telegram again.\n", stderr)
    exit(1)
}

#if DEBUG
LaunchTimeline.start()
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
    installTelegramThemeHooks,
    installInputDataUIHooks,
    LoomTooltip.install,
    installFeatureNavigationHooks,
    installLoomScreens,
    installLoomUpdates,
    installAppActions,
    installLocalAgentHooks,
    installPasscodeUIHooks,
    installNotificationListenerHooks,
    { FeatureFilePanelsHooks.showSavedPathSuccess = { appDelegate?.showSavedPathSuccess($0) } },
    installTelegramLinksHooks,
    installInstantPageRenderHooks,
    installMediaRenderHooks,
    installLottieRenderHooks,
    {
        DispatchQueue.global(qos: .userInitiated).async {
            ImageDecodeClient.shared.prewarm()
        }
    },
    installLockdownChatNavigation,
    installMessageTextUtilsHooks,
    installInstantPageUIHooks,
    installBrowserUIHooks,
    installCallsCoreUIHooks,
    installPaymentsUIHooks,
    installStarsUIHooks,
    installMediaRecorderUIHooks,
    { VideoRecorderPresentationHooks.shared = videoRecorderPresentationHooks() },
    installGalleryUIHooks,
    installPollResultsUIHooks,
    installWallpaperUIHooks,
    installSettingsUIHooks,
    installKeyboardShortcuts,
    installDataUsageUIHooks,
    installStoriesUIHooks,
    installPhoneCallUIHooks,
    installChatHistoryModelHooks,
    installSelectPeersUIHooks,
    installChatInterfaceUIHooks,
    installChatModelPreviewHooks,
    installWidgetEngineService,
    installChatHistoryUIHooks,
    installChatInputUIHooks,
    installChatUIHooks,
    installEntertainmentUIHooks,
    installPeerMediaUIHooks,
    installGroupCallScreenUIHooks,
    installChatListUIHooks,
    installShareUIHooks,
    installChannelAdminUIHooks,
    installAudioPlayerUIHooks,
    installPeerInfoUIHooks,
    installAIAssistantHooks,
    installLoomEngines,
    installInterfaceDirection,
    installLoomAgentScreens,
    installLoomStoreHooks,
    LoomEditorTools.install
]
hookInstallers.forEach { $0() }
#if DEBUG
LaunchTimeline.mark("main.hooksInstalled")
#endif

#if DEBUG
DispatchQueue.main.async { LoomDebugEditor.install(); DevInspector.install(); Mockups.install() }
#endif

LocalBundleResources.install(RemoteAnimations.shared)

DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
    DocumentClient.shared.prewarm()
    DocumentClient.fast.prewarm()
}

#if DEBUG
LaunchTimeline.mark("main.applicationMain")
#endif
_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
