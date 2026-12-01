import ImageDecodeXPC
import Cocoa
import DocumentXPC
import ApiCredentials
import CrashRecoveryUI
import FocusFilterInfrastructure
import LockdownMode
import SharedCore
import LocalAnimations
import TelegramMediaResources
import MediaDecodeXPC

LaunchTimeline.start()

UserDefaults.standard.register(defaults: ["NSViewCanUseGPUAcceleration": false])

if let value = getenv("MallocSpaceEfficient"), String(cString: value) == "1" {
    unsetenv("MallocSpaceEfficient")
    if UserDefaults.standard.object(forKey: "CompactMemoryAllocator") as? Bool == false, let executable = Bundle.main.executablePath {
        execv(executable, CommandLine.unsafeArgv)
    }
}

MediaDecodeClient.shared.prewarm()

SharedCore.initializeOpenSSL()
#if DEBUG
if let profile = ApiEnvironment.isolatedTestProfile, let defaults = UserDefaults(suiteName: "ru.keepcoder.Telegram.isolated." + profile) {
    let standard: @convention(block) (AnyObject) -> UserDefaults = { _ in defaults }
    if let method = class_getClassMethod(UserDefaults.self, #selector(getter: UserDefaults.standard)) {
        method_setImplementation(method, imp_implementationWithBlock(standard))
    }
}
#endif
if LockdownMode.restrictImageFormats() { ImageDecodeImageIOPolicy.restrictFormats() }

if let groupURL = ApiEnvironment.legacyContainerURL {
    armCrashMarker(folder: groupURL.appendingPathComponent(ApiEnvironment.prefix).path)
}

installTelegramThemeHooks()
installGeneralRowsHooks()
installInputDataUIHooks()
installFeatureNavigationHooks()
installLocalAgentHooks()
installPasscodeUIHooks()
installWalletUIHooks()
installFilePanelsHooks()
installTelegramLinksHooks()
installPhoneNumberUtilsHooks()
installInputTextViewHooks()
installInstantPageRenderHooks()
installMediaRenderHooks()
installLottieRenderHooks()
DispatchQueue.global(qos: .userInitiated).async {
    ImageDecodeClient.shared.prewarm()
}
installCollageHooks()
installMessagePermissionsHooks()
installMessageTextUtilsHooks()
installDateSelectorUIHooks()
installInstantPageUIHooks()
installCommunityUIHooks()
installBrowserUIHooks()
installCallsCoreUIHooks()
installAffiliateUIHooks()
installPaymentsUIHooks()
installPremiumUIHooks()
installStarsUIHooks()
installReportUIHooks()
installMediaRecorderUIHooks()
installProxyUIHooks()
installLocationUIHooks()
installPassportUIHooks()
installGalleryUIHooks()
installChatExportUIHooks()
installSessionsUIHooks()
installNotificationSettingsUIHooks()
installLogoutUIHooks()
installSimilarPeersUIHooks()
installGroupsInCommonUIHooks()
installNewsUIHooks()
installLiteModeUIHooks()
installVerifyAgeUIHooks()
installGigagroupUIHooks()
installAddTonBalanceUIHooks()
installBlockedPeersUIHooks()
installStatisticsUIHooks()
installGlobalAutoremoveUIHooks()
installPollResultsUIHooks()
installPasskeysUIHooks()
installForumSettingsUIHooks()
installBusinessUIHooks()
installDeveloperUIHooks()
installInviteLinksUIHooks()
installAvatarEditorUIHooks()
installWallpaperUIHooks()
installCallSettingsUIHooks()
installSettingsUIHooks()
installQuickSwitcherHooks()
installDataUsageUIHooks()
installStoriesUIHooks()
installPhoneCallUIHooks()
installBoostUIHooks()
installMonetizationUIHooks()
installGroupCallUIHooks()
installScreenCaptureUIHooks()
installChatHistoryModelHooks()
installStickerSettingsUIHooks()
installWidgetCardsUIHooks()
installChatPanelsUIHooks()
installSelectPeersUIHooks()
installChatInterfaceUIHooks()
installChatMediaUIHooks()
installWidgetEngineService()
installChatHistoryUIHooks()
installChatInputUIHooks()
installChatUIHooks()
installTranslateUIHooks()
installPreviewSenderUIHooks()
installImageCanvasUIHooks()
installEntertainmentUIHooks()
installPeerMediaUIHooks()
installComposeUIHooks()
installAuthUIHooks()
installGroupCallScreenUIHooks()
installChatListUIHooks()
installShareUIHooks()
installChannelAdminUIHooks()
installPeerModerationUIHooks()
installChannelSettingsUIHooks()
installAudioPlayerUIHooks()
installPeerInfoUIHooks()
installAIAssistantHooks()
LaunchTimeline.mark("main.hooksInstalled")

#if DEBUG
if MediaEncryptionLab.runIfRequested() || ExportPasswordLab.runIfRequested() || OptimizeDatabaseLab.runIfRequested() || PasscodeStrengthWindowLab.runIfRequested() || MonochromeLab.runIfRequested() {
    exit(0)
}
#if !APP_STORE
if UpdateArchitectureLab.runIfRequested() {
    exit(0)
}
#endif
#endif

LocalBundleResources.install(RemoteAnimations.shared)

DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
    DocumentClient.shared.prewarm()
    DocumentClient.fast.prewarm()
}

if #available(macOS 13.0, *) {
    FocusExtensionLifecycle.applicationDidLaunch(appGroupIdentifier: ApiEnvironment.group, buildSource: Bundle.main.object(forInfoDictionaryKey: "SOURCE") as? String)
}

LaunchTimeline.mark("main.applicationMain")
_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
