import ApiCredentials
import TelegramUtils
import TelegramTheme
import TelegramContext
import MapKit
import PlatformServices; import PlatformMac
import AppAnalytics
import FeatureScreensUI
import LocalAgent
import AIAssistantUI
import InputDataUI
import LoomCore
import LoomTelegramAPI
import TelegramCoreBackend
import LoomUI
import Foundation
import SettingsUI
import SwiftSignalKit
import TelegramCore
import WalletUI

extension AccountContext {
    func telegramReadLibraries(grants: Set<TelegramReadPermission> = []) -> LoomLibraries {
        TelegramReadLibrary.make(backend: LoomTelegramEngineReadBackend(engine: engine, accountManager: sharedContext.accountManager, visibility: LoomAppDataAccountHooks.visibility(account)), grants: grants)
    }
}

extension AccountContext: LoomUIContextProviding {
    var loomUI: LoomUIEnvironment { telegramLoomUI }
    var loomImages: LoomImageSource? { pageImages { $0.register("map:", loader: loomMapSnapshot) } }
}

private func loomMapSnapshot(_ name: String, size: CGSize, scale _: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
    let parts = name.dropFirst("map:".count).split(separator: ":")
    let point = parts.first?.split(separator: ",").compactMap { Double($0) } ?? []
    guard point.count == 2, size.width > 0, size.height > 0 else { return nil }
    let options = MKMapSnapshotter.Options()
    options.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: point[0], longitude: point[1]), span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005))
    options.size = size
    if parts.last == "thumbnail" {
        options.showsPointsOfInterest = false
    } else {
        options.showsBuildings = false
        if #available(macOS 10.14, *) { options.appearance = theme.colors.appearance.nsAppearance }
    }
    let snapshotter = MKMapSnapshotter(options: options)
    snapshotter.start(with: .global()) { result, _ in
        let image = result?.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        DispatchQueue.main.async { deliver(image, false) }
    }
    return { snapshotter.cancel() }
}

enum LoomAppDataInstall {
    private static var appBackend: LoomAppDataAppBackend?

    static func install(_ libraries: LoomLibraries) {
        AppData.install(libraries, deviceModel: { ApiEnvironment.systemDeviceModel ?? "" }, transferAddress: normalizedWalletAddress, appendShortcut: LoomAppDataAIAssistant.appendShortcut, sidebarSymbol: AIAssistantLoomScreens.sidebarSymbol, backend: AppData.backend(app))
    }

    private static var appChannel: String {
        #if STABLE
        return "Stable"
        #elseif APP_STORE
        return "AppStore"
        #elseif ALPHA
        return "Alpha"
        #else
        return "Beta"
        #endif
    }

    private static func app() -> LoomAppDataAppBackend? {
        if let appBackend { return appBackend }
        guard let shared = appDelegate?.sharedApplicationContextValue?.sharedContext else { return nil }
        let backend = AppData.application(shared,
            info: { LoomAppInfo(name: appName, channel: appChannel, liquidGlass: System.liquidGlassAvailable) },
            update: loomAppUpdates(), updateAction: loomAppUpdateAction, features: AIAssistantService.shared.assistantTabVisibility |> map { assistantTab in
                #if STABLE || APP_STORE
                let plugins = false
                #else
                let plugins = true
                #endif
                return ["assistantTab": assistantTab, "plugins": plugins, "loomDeveloper": DeveloperLoomTools.showsInGeneralSettings]
            },
            sendKeyChanged: { Analytics.shared.send(AnalyticsEvents.settingsChange(.chatSendWith($0 == "cmd_enter" ? .cmdEnter : .enter))) })
        appBackend = backend; return backend
    }
}

extension AccountContext {
    func makeLoomAppData() -> LoomAppDataAccountBackend {
        let account = self.account
        var wallet: (any LoomBackendFeatures)?
        if #available(macOS 10.15, *) { wallet = WalletFeatures(context: self) }
        let assistant = AIAssistantLoomScreens { [weak self] in self?.diceCache.animatedEmojies(for: $0) ?? .single([:]) }
        var hooks = LoomAppDataAccountHooks(wallet: wallet, assistant: assistant, context: self, visibility: LoomAppDataAccountHooks.visibility(account))
        hooks.connect(self)
        hooks.walletProtection = PasscodeCredentialHooks.shared.walletProtection() |> map { $0.map { (enabled: $0.enabled, biometricsEnabled: $0.biometricsEnabled) } }
        if #available(macOS 10.15, *) {
            hooks.walletBalance = deferred { [weak self] in self?.walletContext?.refreshedBalance ?? .single(nil) }
        }
        return LoomAppDataAccountBackend(engine: engine, hooks: hooks)
    }
}
