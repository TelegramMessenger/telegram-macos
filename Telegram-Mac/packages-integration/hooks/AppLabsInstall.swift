#if DEBUG
import AppKit
import AppLabs
import BuildConfig
import CallsUI
import ChatExportUI
import InputDataUI
import LoomTelegramEngineReads
import SwiftSignalKit
import TelegramMedia
import TelegramTheme
import TGUIKit
import WidgetUI

extension LoomTelegramEngineReadBackend: @retroactive AppLabsHistoryReader {}
extension EncryptedExportLab: @retroactive AppLabsEncryptedExport {}

func installAppLabs() {
    AppLabs.install(AppLabsHooks(
        loomUI: { telegramLoomUI },
        loomLibraries: { telegramLoomLibraries },
        agentTools: { LoomDebugEditor.agentTools },
        exportTheme: { LoomDebugEditor.exportTheme(to: $0) },
        editorConfiguration: { id, url in
            LoomScreenCatalog.editorConfiguration(id: id, bundledURL: url, environment: telegramLoomUI, completion: LoomEditorTools.completion, themes: LoomEditorTools.themes)
        },
        showChatList: { $0.bindings.mainViewController.showChatList() },
        setBindings: { ($0 as! AccountContext).bindings = $1 },
        navigateToChat: { navigation, account, peerId, animated in
            navigateToChat(navigation: navigation, context: account as! AccountContext, chatLocation: .peer(peerId), animated: animated, navigationStyle: animated ? .push : ViewControllerStyle.none)
        },
        historyReader: { context in
            (context as! AccountContext).loomTelegramReadBackend(visibility: .single(.unfiltered))
        },
        installLabLottieRenderer: {
            makeLottieRenderer = { data, color, fitzModifier in
                makeAppLottieRenderer(data, color: color, fitzModifier: fitzModifier)
            }
        },
        applyColdStartStrings: { _ = ColdStartStrings.applyStored(in: $0) },
        makeSharedContext: { accountManager, networkArguments, root, encryption in
            SharedAccountContext(accountManager: accountManager, networkArguments: networkArguments, rootPath: root, encryptionParameters: encryption, appEncryption: AppEncryptionParameters(path: root), displayUpgradeProgress: { _ in })
        },
        makeOfflineContext: { shared, window, account in
            AccountContext(sharedContext: shared as! SharedAccountContext, window: window, account: account, isExternal: true)
        },
        implementGroupCallSchedule: { GroupCallDisplayAsLoomLibrary.implementSchedule($0, context: nil) },
        makeEncryptedExport: { EncryptedExportLab(window: $0, password: $1, pasteboard: $2) },
        mountMonochromeAppearanceCard: mountMonochromeAppearanceCard
    ))
}

private func mountMonochromeAppearanceCard(_ tipsHost: View, _ modes: View, _ isDark: Bool) {
    let card = WidgetView<View>(frame: NSMakeRect(10, 6, 300, 318))
    tipsHost.addSubview(card)
    card.dataView = modes
    let buttons: [WidgetData.Button] = [
        .init(text: { "System" }, selected: { false }, image: { theme.icons.empty_chat_system }, click: {}),
        .init(text: { "Dark" }, selected: { isDark }, image: { isDark ? theme.icons.empty_chat_dark_active : theme.icons.empty_chat_dark }, click: {}),
        .init(text: { "Light" }, selected: { !isDark }, image: { !isDark ? theme.icons.empty_chat_light_active : theme.icons.empty_chat_light }, click: {}),
    ]
    card.update(.init(title: { "Appearance" }, desc: { "You can change these settings in **Appearance**." }, descClick: {}, buttons: buttons, contentHeight: 168))
    card.layout()
}
#endif
