import Cocoa
import Postbox
import TelegramUtils
import InAppSettings
import TelegramMediaUtils
import SwiftSignalKit
import TGUIKit
import TelegramTheme
import FeatureBadgeArtwork
import Localization
import ColorPalette
import TelegramIconsTheme
import LoomUI
import LoomCompilerXPC
#if DEBUG
import LoomTools
#endif
import LoomTelegram
import Loom2D
import Loom3D
import LoomAudio
import ModelPreviewCore
import AlertsUI
import LockdownDialogs
import LoomCore
import LoomTelegramAPI
import AffiliateUI
import CalendarUI
import SettingsUI
import FeatureNavigation
import InputDataUI
import SessionsUI
import TelegramCore
import LocalAnimations
import InlineStickerLayer
import TelegramMedia
import ChatUI
import InputTextView
import CallsUI
import GroupCallScreenUI
import AIAssistantUI
import ChannelSettingsUI
import CurrencyFormat
import ShortPeerRow
import ChatListUI
import AudioPlayerCore
import HiddenChats
import PasscodeCore
import TelegramContext
import EntertainmentUI
import BuildConfig
import BusinessUI
import EditTagLabelUI
import AddTonBalanceUI
import PremiumStatusViews
import SelectCountryUI
import VerifyAgeUI
import InviteLinksUI
import CommunityUI
import LocationUI
import StarsUI
import MonetizationUI
import DataUsageUI
import StoriesUI
import NewsUI

private var loomScreenOverrides: URL? {
    #if DEBUG
    if let directory = ProcessInfo.processInfo.environment["TG_LOOM_OVERRIDES"], !directory.isEmpty {
        return URL(fileURLWithPath: directory, isDirectory: true)
    }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Telegram Loom Screens")
    #else
    var flavour = Bundle.main.infoDictionary?["TGLoomFlavour"] as? String ?? "app"
    if flavour.isEmpty || !flavour.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
        flavour = "app"
    }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Telegram Loom Customizations", isDirectory: true).appendingPathComponent(flavour, isDirectory: true)
    #endif
}

private var loomRequiresSignedOverrides: Bool {
    #if DEBUG
    return ProcessInfo.processInfo.environment["TG_LOOM_SIGNED_OVERRIDES"] == "1"
    #else
    return true
    #endif
}

private var loomOverrideTrust: LoomTrust {
    #if DEBUG
    if let directory = ProcessInfo.processInfo.environment["TG_LOOM_OVERRIDES"], !directory.isEmpty { return .app }
    #endif
    return .user
}

private let loomOverrideSigner: LoomOverrideSigner = LoomOverrideSigner {
    guard #available(macOS 10.15, *), let group = try? PasscodeEnvironment.shared.sharedAccessGroup() else { return nil }
    let key = readDatabaseDeviceKey(service: PasscodeKeychainScope.service("org.telegram.loom.override-key.v1"), account: "overrides", accessGroup: group, create: true, keychain: .system())
    return key.status == .available ? key.key : nil
}

func installLoomEngines() {
    LoomNavigationBarLayout.install { telegramLoomUI.resolver }
    Popover.protectOpeningPress = LoomView.protectOpeningPress(in:)
    LoomShaders.allowsDocumentPrograms = false
    installLoomAppMenu()
    installLoomSandboxNatives()
    LoomModalView.installWindowEscapeHandler = { window, handleEscape in
        guard let window = window as? Window else { return nil }
        let owner = NSObject()
        window.set(escape: { _ in
            handleEscape()
            return .invoked
        }, with: owner, priority: .modal)
        return { [weak window] in
            window?.removeAllHandlers(for: owner)
        }
    }
    LoomModalView.isExternalOverlayRoot = isNativeModalOverlayRoot
    LoomModalView.floatsAboveModals = { $0 is LoomFloatingAboveModals || $0 is FloatingAboveModals }
    modalExternalOverlayRoot = LoomModalView.isOverlayRoot
    LoomModalView.resolveWindowTarget = { window in
        guard let window = window as? Window else { return nil }
        let redirected = modalWindowRedirect?(window) ?? window
        let nativeOverlay = ModalOverlayPresentation.resolve(for: redirected)
        let target = nativeOverlay?.window ?? redirected
        let overlay = nativeOverlay.map { overlay in
            LoomModalOverlayPresentation.adopt(
                window: overlay.window,
                main: overlay.mainWindow,
                source: overlay.sourceWindow,
                retaining: overlay,
                observeClosing: overlay.observeClosing
            )
        }
        return .init(window: target, parent: modalParentViewRedirect?(target), inset: target.modalInset, overlay: overlay)
    }
    Loom2D.install()
    Loom3D.install()
    LoomAudio.install()
    Loom3D.modelLoader = { name, completion in
        guard !name.contains("/"), !name.contains("\\"), !name.hasPrefix(".") else {
            completion(nil)
            return
        }
        let ext = (name as NSString).pathExtension.lowercased()
        let base = (name as NSString).deletingPathExtension
        guard ModelPreviewFormat.importExtensions.contains(ext),
              let url = Bundle.main.url(forResource: base, withExtension: ext) else {
            #if DEBUG
            if name == "hero.usdz" {
                completion(DemoCharacter3D.payload().encoded())
                return
            }
            if name == DemoGLTF3D.name {
                let demo = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("loom-demo-" + DemoGLTF3D.name)
                if (try? DemoGLTF3D.glb().write(to: demo, options: .atomic)) != nil {
                    ModelPreviewRemote.shared.importModel(path: demo.path, fileExtension: ext) { result in
                        if case let .success(data) = result {
                            completion(data)
                        } else {
                            completion(nil)
                        }
                    }
                    return
                }
            }
            #endif
            completion(nil)
            return
        }
        ModelPreviewRemote.shared.importModel(path: url.path, fileExtension: ext) { result in
            if case let .success(data) = result {
                completion(data)
            } else {
                completion(nil)
            }
        }
    }
}

let telegramLoomLibraries: LoomLibraries = {
    let libraries = LoomTelegramLibraries.registry()
    AppMenu.external = (isShown: { LoomMenuPresenter.isShown(excluding: $0) }, closeAll: { LoomMenuPresenter.closeAll() })
    AppMenu.externalKeepOpen = { LoomMenuPresenter.keepOpenOnNextMouseUp() }
    AppMenu.externalPresenter = {
        StoryVolumeLoomMenu.present($0, event: $1, for: $2, media: loomMenuMedia)
            || StoryViewerLoomMenus.present($0, event: $1, for: $2, media: loomMenuMedia)
            || ChatInputMenuLoom.present($0, event: $1, for: $2)
    }
    func account(_ call: LoomCall) -> AccountContext? {
        (call.origin as? NSView).flatMap { LoomScreenController.account(of: $0) as? AccountContext }
    }
    func window(_ call: LoomCall) -> Window? {
        ((call.origin as? NSView)?.window as? Window) ?? account(call)?.window ?? (NSApp.keyWindow as? Window) ?? (NSApp.mainWindow as? Window)
    }
    libraries.implementAction("ui.confirm") { args, call in
        guard let window = window(call) else { return }
        let event = args[0].text
        let destructive = args.count > 4 && args[4].isTruthy
        let cancel = args.count > 5 && !args[5].text.isEmpty ? args[5].text : L.alert.cancel
        verifyAlert(for: window, header: args[1] == .null ? appName : args[1].text, information: args[2].text, ok: args.count > 3 && !args[3].text.isEmpty ? args[3].text : L.alert.ok, cancel: cancel, isDestructive: destructive, successHandler: { _ in
            call.send(event, [])
        })
    }
    libraries.implementAsync("ui.confirm") { args, call in
        guard let window = window(call), args.count >= 2 else { call.reply(.bool(false)); return }
        let destructive = args.count > 3 && args[3].isTruthy
        let cancel = args.count > 4 && !args[4].text.isEmpty ? args[4].text : L.alert.cancel
        verifyAlert(for: window, header: args[0] == .null ? appName : args[0].text, information: args[1].text, ok: args.count > 2 && !args[2].text.isEmpty ? args[2].text : L.alert.ok, cancel: cancel, isDestructive: destructive, successHandler: { _ in
            call.reply(.bool(true))
        }, cancelHandler: {
            call.reply(.bool(false))
        }, onDeinit: {
            call.reply(.bool(false))
        })
    }
    libraries.implementAction("ui.choose") { args, call in
        guard let window = window(call) else { return }
        let event = args[0].text
        let option = args[2].text.isEmpty ? nil : args[2].text
        let header = args.count > 3 && !args[3].text.isEmpty ? args[3].text : appName
        verifyAlert_button(for: window, header: header, information: args[1].text, option: option, successHandler: { result in
            call.send(event, [.int(result == .thrid ? 1 : 0)])
        })
    }
    libraries.implementAsync("ui.choose") { args, call in
        guard let window = window(call), args.count >= 2 else { call.reply(.null); return }
        let option = args[1].text.isEmpty ? nil : args[1].text
        let header = args.count > 2 && !args[2].text.isEmpty ? args[2].text : appName
        verifyAlert_button(for: window, header: header, information: args[0].text, option: option, successHandler: { result in
            call.reply(.int(result == .thrid ? 1 : 0))
        }, cancelHandler: {
            call.reply(.null)
        }, onDeinit: {
            call.reply(.null)
        })
    }
    libraries.implementAction("ui.confirmOption") { args, call in
        guard let window = window(call), args.count >= 4 else { return }
        let event = args[0].text
        let header = args.count > 4 && args[4] != .null ? args[4].text : appName
        verifyAlert(for: window, header: header, information: args[1].text, ok: args[2].text, option: args[3].text, optionIsSelected: args.count > 5 && args[5].isTruthy, successHandler: { result in
            call.send(event, [.bool(result == .thrid)])
        })
    }
    libraries.implementAction("ui.done") { args, call in
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return }
        screen.finish(args.first ?? .null)
    }
    libraries.implementAction("ui.push") { args, call in
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view), let id = args.first?.text, !id.isEmpty else { return }
        var state: [String: Value] = [:]
        if args.count > 1, case let .record(record) = args[1] {
            for (key, value) in record { state[key] = value }
        }
        screen.pushPage(id, state: state, event: args.count > 2 ? args[2].text : "")
    }
    libraries.implementAction("ui.open") { args, call in
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view), let id = args.first?.text, !id.isEmpty else { return }
        var state: [String: Value] = [:]
        if args.count > 1, case let .record(record) = args[1] {
            for (key, value) in record { state[key] = value }
        }
        let presentation = args.count > 2 ? LoomScreenPresentation(rawValue: args[2].text) ?? .automatic : .automatic
        if let context = account(call) {
            LoomScreens.open(id, context: context, state: state, presentation: presentation, trust: screen.trust, navigation: screen.navigationController)
        } else if let controller = LoomScreens.controller(id, environment: screen.environment, account: nil, state: state, trust: screen.trust) {
            _ = LoomScreens.present(controller, presentation: presentation, push: { screen.navigationController?.push($0) }, show: { modal in
                if let win = window(call) {
                    showModal(with: modal, for: win)
                }
            })
        }
    }
    libraries.implementAction("ui.info") { args, call in
        guard let window = window(call) else { return }
        alert(for: window, info: args[0].text)
    }
    libraries.implementAction("ui.success") { args, call in
        guard let window = window(call) else { return }
        _ = showModalSuccess(for: window, icon: theme.icons.successModalProgress, delay: args.first?.asDouble ?? 1.0).start()
    }
    libraries.implementAction("ui.beep") { _, _ in
        NSSound.beep()
    }
    libraries.implementAction("ui.shake") { args, call in
        (call.origin as? LoomView)?.shake(id: args[0].text, silent: args.count > 1 && args[1].isTruthy)
    }
    libraries.implementAction("ui.shakeWhole") { args, call in
        (call.origin as? LoomView)?.shakeWhole(id: args[0].text)
    }
    libraries.implementAction("ui.focus") { args, call in
        guard let view = call.origin as? LoomView, view.focusField(id: args[0].text), args.count > 1, args[1].isTruthy else { return }
        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
    }
    libraries.implementAction("ui.unfocus") { _, call in
        guard let view = call.origin as? LoomView else { return }
        DispatchQueue.main.async { [weak view] in
            guard let view, view.focusedFieldId != nil else { return }
            _ = view.window?.makeFirstResponder(nil)
        }
    }
    libraries.implementSource("ui.after") { args, _, update in
        update(.bool(false))
        let item = DispatchWorkItem { update(.bool(true)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, args.first?.asDouble ?? 0), execute: item)
        return { item.cancel() }
    }
    libraries.implementAction("ui.reveal") { args, call in
        guard let view = call.origin as? LoomView, let id = args.first?.text, !id.isEmpty else { return }
        view.revealWhenReady(id: id, flash: args.count > 1 ? args[1].isTruthy : true)
    }
    libraries.implementAction("ui.revealMinimal") { args, call in
        guard let view = call.origin as? LoomView, let id = args.first?.text, !id.isEmpty, args.count > 1 else { return }
        view.revealMinimalWhenReady(id: id, edge: args[1].text, previous: args.count > 2 ? args[2].text : nil)
    }
    libraries.implementAction("ui.toast") { args, call in
        guard let window = window(call) else { return }
        showModalText(for: window, text: args[0].text, title: args.count > 1 && !args[1].text.isEmpty ? args[1].text : nil)
    }
    libraries.implementAction("ui.alert") { args, call in
        guard let window = window(call) else { return }
        let event = args.count > 2 ? args[2].text : ""
        showModalText(for: window, text: args[0].text, button: args.count > 1 && !args[1].text.isEmpty ? args[1].text : nil, callback: { _ in
            if !event.isEmpty { call.send(event, []) }
        })
    }
    func push(_ call: LoomCall, _ make: (AccountContext) -> ViewController?) {
        guard let context = account(call), let controller = make(context) else { return }
        context.bindings.rootNavigation().push(controller)
    }
    libraries.implementAction("ui.closeModals") { args, call in
        if args.first?.isTruthy == true {
            guard let window = window(call) else { return }
            closeAllModals(window: window)
        } else {
            closeAllModals()
        }
    }
    libraries.implementAction("ui.menu") { args, call in
        guard args.count >= 2, let view = call.origin as? LoomView else { return }
        let event = args[0].text
        let items = LoomMenuItem.parse(args[1])
        let hoverEvent = args.count > 2 ? args[2].text : ""
        let hover: ((Value) -> Void)? = hoverEvent.isEmpty ? nil : { call.send(hoverEvent, [$0]) }
        loomShowMenu(view, items, context: account(call)?.loomUI.context ?? telegramLoomUI.context, hover: hover) { call.send(event, [$0]) }
    }
    libraries.implementAction("ui.popover") { args, call in
        guard args.count == 3, let view = call.origin as? LoomView, let context = account(call), let screen = LoomScreenController.owner(of: view), let anchor = view.popoverAnchor(id: args[0].text) else { return }
        let event = args[2].text
        switch args[1].text {
        case "sticker":
            let popover = screen.hostObject("ui.popover.sticker") { LoomStickerPopover(context) }
            popover.onPick = { [weak screen] file in
                guard let screen else { return }
                call.send(event, [.string(screen.stickerFiles.register(file))])
            }
            popover.show(for: anchor)
        default:
            return
        }
    }
    libraries.implementAction("ui.pass") { _, call in
        guard let view = call.origin as? NSView else { return }
        LoomScreenController.owner(of: view)?.passKey()
    }
    libraries.implementAction("ui.pickDate") { args, call in
        guard args.count >= 4, let context = account(call), let window = window(call) else { return }
        let event = args[0].text
        let start = LoomDatePick.start(current: args[1], ahead: args.count > 4 ? args[4] : nil, now: Date())
        AppActions.perform(.featureSelectDate, context, (window, start, nil, .date(title: args[2].text, doneTitle: args[3].text), nil, { date, _ in
            call.send(event, [.int(Int(date.timeIntervalSince1970))])
        }, nil, nil))
    }
    libraries.implementAction("account.add") { _, call in
        guard let context = account(call) else { return }
        context.sharedContext.beginNewAuth(testingEnvironment: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
    }
    libraries.implementAction("account.logout") { _, call in
        guard let context = account(call) else { return }
        _ = logoutFromAccount(id: context.account.id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
        FastSettings.clear_uuid(context.account.id.int64)
    }
    libraries.implementSource("account.canAdd") { _, call, update in
        guard let context = account(call) else { return {} }
        let disposable = (context.sharedContext.activeAccountsWithInfo |> deliverOnMainQueue).start(next: { info in
            update(.bool(info.accounts.count < 3))
        })
        return { disposable.dispose() }
    }
    libraries.implementAsync("account.logoutWarning") { _, call in
        guard let context = account(call) else { call.reply(.null); return }
        let disposable = (walletLogoutConfirmationText(context: context) |> take(1) |> deliverOnMainQueue).start(next: { text in
            call.reply(.string(text))
        }, completed: {
            call.reply(.null)
        })
        call.onCancel { disposable.dispose() }
    }
    libraries.implementAction("navigate.passcode") { _, call in
        push(call) { LoomScreens.controller("settings.passcode_settings", context: $0) }
    }
    libraries.implementAction("navigate.storage") { _, call in
        guard let context = account(call), let controller = StorageUsageController(context) else { return }
        context.bindings.rootNavigation().push(controller)
    }
    libraries.implementAction("navigate.changePhone") { _, call in
        guard let context = account(call), let intro = LoomScreens.controller("settings.phone.intro", context: context) else { return }
        let navigation = MajorNavigationController(type(of: intro), intro, context.window)
        navigation.alwaysAnimate = true
        navigation._frameRect = NSMakeRect(0, 0, 350, 400)
        navigation.readyOnce()
        showModal(with: navigation, for: context.window)
    }
    libraries.implementAction("navigate.support") { _, call in
        guard let context = account(call) else { return }
        _ = showModalProgress(signal: context.engine.peers.supportPeerId(), for: context.window).start(next: { peerId in
            guard let peerId = peerId else { return }
            confirmLockdownChatNavigation(context: context, peerId: peerId) {
                context.bindings.rootNavigation().push(ChatController(context: context, chatLocation: .peer(peerId)))
            }
        })
    }
    libraries.implementAction("navigate.faq") { _, call in
        guard let context = account(call) else { return }
        openFaq(context: context)
    }
    libraries.implementAction("navigate.premium") { args, call in
        guard let context = account(call) else { return }
        let source = args.first.flatMap { SettingsPremiumSource(rawValue: $0.text) } ?? .settings
        AppActions.perform(.settingsShowPremiumBoarding, context, (source, args.count > 1 && args[1].isTruthy, context.window, nil))
    }
    libraries.implementAction("navigate.link") { args, call in
        guard let window = window(call), let url = URL(string: args[0].text), loomOpenableLinkSchemes.contains(url.scheme?.lowercased() ?? "") else { return }
        confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: args[0].text, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
            if confirmed { NSWorkspace.shared.open(url) }
        }
    }
    libraries.implementAction("navigate.aiChat") { _, call in
        guard let context = account(call) else { return }
        openAIAssistantChat(context)
    }
    libraries.implementAction("navigate.chat") { args, call in
        guard let context = account(call), let id = Int64(args[0].text) else { return }
        ChatUIHooks.shared.navigateToChat(context.bindings.rootNavigation(), context, .peer(PeerId(id)))
    }
    libraries.implementSource("account.isPremium") { _, call, update in
        guard let context = account(call) else { return {} }
        update(.bool(context.isPremium))
        let disposable = (getPeerView(peerId: context.peerId, postbox: context.account.postbox) |> deliverOnMainQueue).start(next: { peer in
            update(.bool(peer?.isPremium ?? context.isPremium))
        })
        return { disposable.dispose() }
    }
    libraries.implementSource("archive.newChatsAvailable") { _, call, update in
        guard let context = account(call) else { return {} }
        update(.bool(AutoarchiveConfiguration.with(appConfiguration: context.appConfiguration).autoarchive_setting_available))
        return {}
    }
    libraries.implementSource("media.audio") { _, call, update in
        guard let context = account(call) else { return {} }
        let observer = LoomAudioObserver(update)
        let disposable = (context.sharedContext.inlineAudioController |> deliverOnMainQueue).start(next: { controller in
            observer.attach(controller)
        })
        return {
            disposable.dispose()
            observer.attach(nil)
        }
    }
    libraries.implementAction("media.playOrPause") { args, call in
        guard let context = account(call), let key = args.first?.text else { return }
        if let id = LoomAudioObserver.messageId(key), let controller = context.sharedContext.getAudioPlayer(), controller.playOrPause(id) {
            return
        }
        call.send("audioNotQueued", [.string(key)])
    }
    libraries.implementSource("peers.get") { args, call, update in
        guard let context = account(call) else { return {} }
        let ids = (args.first?.asList ?? []).compactMap { value in value.asInt.map { PeerId(Int64($0)) } ?? Int64(value.text).map { PeerId($0) } }
        guard !ids.isEmpty else {
            update(.list([]))
            return {}
        }
        let avatars = LoomPeerRecords.avatars(call, context)
        let disposable = (combineLatest(ids.map { context.account.viewTracker.peerView($0) }) |> deliverOnMainQueue).start(next: { views in
            avatars?.update(views.compactMap { peerViewMainPeer($0) } + views.compactMap { view in (peerViewMainPeer(view) as? TelegramChannel)?.linkedMonoforumId.flatMap { view.peers[$0] } })
            update(.list(views.compactMap { LoomPeerRecords.record($0, context) }))
        })
        return { disposable.dispose() }
    }
    libraries.implementSource("account.personalChannels") { _, call, update in
        guard let context = account(call) else { return {} }
        let avatars = LoomPeerRecords.avatars(call, context)
        let channels = combineLatest(context.engine.peers.adminedPublicChannels(scope: .forPersonalProfile), HiddenChatsContext.context(for: context.account).visibility)
            |> map { peers, visibility in peers.filter { visibility.isVisible($0.peer.id) } }
            |> mapToSignal { peers -> Signal<[(TelegramAdminedPublicChannel, PeerView)], NoError> in
                guard !peers.isEmpty else { return .single([]) }
                return combineLatest(peers.map { context.account.viewTracker.peerView($0.peer.id) }) |> map { Array(zip(peers, $0)) }
            }
        let selected = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: context.peerId))
        var current = ""
        let disposable = (combineLatest(channels, selected) |> deliverOnMainQueue).start(next: { channels, selected in
            if case let .known(value) = selected {
                current = value.map { String($0.peerId.toInt64()) } ?? ""
            }
            avatars?.update(channels.compactMap { peerViewMainPeer($0.1) })
            let records: [Value] = channels.compactMap { channel, view in
                guard case var .record(record)? = LoomPeerRecords.record(view, context) else { return nil }
                record["subscribers"] = channel.subscriberCount.map { .int(Int($0)) } ?? .null
                return .record(record)
            }
            update(.record(["ready": .bool(true), "selected": .string(current), "channels": .list(records)]))
        })
        return { disposable.dispose() }
    }
    libraries.implementAction("account.setPersonalChannel") { args, call in
        guard let context = account(call) else { return }
        let channel = args.first.flatMap { Int64($0.text) }.map { TelegramPersonalChannel(peerId: PeerId($0), subscriberCount: nil, topMessageId: nil) }
        _ = context.engine.accountData.updatePersonalChannel(personalChannel: channel).startStandalone()
    }
    libraries.implementAction("navigate.createChannel") { _, call in
        account(call)?.composeCreateChannel()
    }
    CallSettingsLoom.install(libraries)
    CallFeedbackLoom.install(libraries)
    RTMPStartLoomLibrary.install(libraries)
    AIAgentAccessLoom.install(libraries)
    libraries.implementAction("navigate.back") { _, call in
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return }
        if let modal = screen.modal { modal.close() } else { screen.leave() }
    }
    AIAssistantLoomLibrary.install(libraries)
    AIAssistantGroupLoomLibrary.install(libraries)
    AIRoutineLoomLibrary.install(libraries)
    AIAssistantAutomationLoomLibrary.install(libraries)
    AIShortcutLoomLibrary.install(libraries)
    BusinessHoursLoom.install(libraries)
    BusinessLocationLoom.install(libraries)
    EditTagLabelLoomLibrary.install(libraries)
    AddTonBalanceLoomLibrary.install(libraries)
    SelectCountryLoomLibrary.install(libraries)
    VerifyAgeLoomLibrary.install(libraries)
    VCardLoomLibrary.install(libraries)
    InputURLFormatterLoomLibrary.install(libraries)
    ContactsLoomLibrary.install(libraries)
    CommunityPickerLoomLibrary.install(libraries)
    NewContactLoomLibrary.install(libraries)
    StarsLoomLibrary.install(libraries)
    libraries.implement("format.currency") { args in
        guard args.count == 2, let amount = args[0].asInt else { return .null }
        return .string(formatCurrencyAmount(Int64(amount), currency: args[1].text))
    }
    func updateLiteMode(_ call: LoomCall, _ f: @escaping (LiteMode) -> LiteMode) {
        guard let context = account(call) else { return }
        _ = updateBaseAppSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.updateLiteMode(f) }).start(completed: {
            delay(0.1, closure: {
                telegramUpdateTheme(theme.new(), animated: false)
            })
        })
    }
    libraries.implementSource("liteMode.state") { _, call, update in
        guard let context = account(call) else { return {} }
        let disposable = (baseAppSettings(accountManager: context.sharedContext.accountManager) |> deliverOnMainQueue).start(next: { settings in
            let lite = settings.liteMode
            update(.record([
                "enabled": .bool(lite.enabled),
                "lowBattery": .int(Int(lite.lowBatteryPercent)),
                "liquidGlass": .bool(lite.liquidGlassEnabled),
                "liquidGlassAvailable": .bool(System.liquidGlassAvailable),
                "keys": .list(LiteMode.allKeys.map { .record(["key": .string($0.rawValue), "on": .bool(lite.isEnabled(key: $0))]) }),
            ]))
        })
        return { disposable.dispose() }
    }
    libraries.implementAction("liteMode.toggle") { _, call in
        updateLiteMode(call) { current in
            var current = current
            current.enabled = !current.enabled
            return current
        }
    }
    libraries.implementAction("liteMode.setLowBattery") { args, call in
        guard let percent = args.first?.asInt, percent >= 10, percent <= 100, percent % 10 == 0 else { return }
        updateLiteMode(call) { current in
            var current = current
            current.lowBatteryPercent = Int32(percent)
            return current
        }
    }
    libraries.implementAction("liteMode.toggleKey") { args, call in
        guard let key = args.first.flatMap({ LiteModeKey(rawValue: $0.text) }), LiteMode.allKeys.contains(key) else { return }
        updateLiteMode(call) { current in
            var current = current
            if current.keys.contains(key) {
                current.keys.removeAll(where: { $0 == key })
            } else {
                current.keys.append(key)
            }
            return current
        }
    }
    libraries.implementAction("liteMode.toggleLiquidGlass") { _, call in
        updateLiteMode(call) { current in
            var current = current
            current.liquidGlassEnabled = !current.liquidGlassEnabled
            return current
        }
    }
    SessionsLoomLibrary.install(libraries)
    return libraries
}()

let loomMenuMedia: LoomNativeControlFactory = { element, _ in LoomMediaControl.menu(element.style.image) }

func installLoomAppMenu() {
    LoomAppMenuHooks.media = loomMenuMedia
    LoomAppMenuHooks.hasIcon = { LocalAnimatedSticker(rawValue: $0) != nil }
    LoomAppMenuHooks.lottie = { item, color in (item.itemImage?(color, item) as? AppMenuAnimatedImage)?.localSticker.rawValue }
    LoomAppMenuHooks.emoji = InlineStickerItem.loomEmojiId
    LoomAppMenuHooks.images = { view in
        guard let context = (LoomScreenController.account(of: view) as? AccountContext) ?? (appDelegate?.currentContext) else { return nil }
        let images = LoomImagePipeline()
        images.inlineMediaFactory = { [weak context] id, size, tint in
            guard let context else { return nil }
            return LoomAnimatedEmoji.make(id, size: size, tint: tint, context: context, animated: true)
        }
        return images
    }
    LoomAppMenu.install()
}

@discardableResult
func loomShowMenu(_ view: LoomView, _ items: [LoomMenuItem], context: LoomUIContext, event: NSEvent? = nil, hover: ((Value) -> Void)? = nil, send: @escaping (Value) -> Void) -> LoomMenuPresenter? {
    view.showMenu(items, context: context, media: loomMenuMedia, hasIcon: { LocalAnimatedSticker(rawValue: $0) != nil }, event: event, hover: hover.map { hover in { hover($0.reply) } }) { send($0.reply) }
}

let telegramLoomUI: LoomUIEnvironment = LoomUIEnvironment(overrides: loomScreenOverrides, signer: loomOverrideSigner, requireSignatures: loomRequiresSignedOverrides, overrideTrust: loomOverrideTrust, themeKey: { ObjectIdentifier(theme) }, retheme: { context in
    telegramLoomRetheme(&context, theme)
}) {
    telegramLoomContext(theme)
}

func telegramLoomEnvironment(_ presentation: TelegramPresentationTheme) -> LoomUIEnvironment {
    presentation === theme ? telegramLoomUI : LoomUIEnvironment(overrides: loomScreenOverrides, signer: loomOverrideSigner, requireSignatures: loomRequiresSignedOverrides, overrideTrust: loomOverrideTrust) { telegramLoomContext(presentation) }
}

private let loomOpenableLinkSchemes: Set<String> = ["http", "https", "mailto", "tg", "ton"]

private let loomSymbolImages = NSCache<NSString, CGImage>()

func loomSymbolImage(_ name: String, colors: ColorPalette) -> CGImage? {
    guard name.hasPrefix("symbol:") else { return nil }
    let parts = name.split(separator: ":").map(String.init)
    guard parts.count == 4 || (parts.count == 5 && parts[4] == "row"), let size = Double(parts[2]) else { return nil }
    let color: NSColor
    switch parts[3] {
    case "accent": color = colors.accent
    case "gray": color = colors.grayText
    case "red": color = colors.redUI
    default: color = colors.text
    }
    let key = "\(name)|\(String(describing: color))" as NSString
    if let cached = loomSymbolImages.object(forKey: key) { return cached }
    guard #available(macOS 11.0, *), let base = NSImage(systemSymbolName: parts[1], accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .regular)) else { return nil }
    var image = base.precomposed(color)
    if parts.count == 5, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: image.bitmapInfo.rawValue) {
        context.interpolationQuality = .none
        context.translateBy(x: 0, y: CGFloat(image.height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        image = context.makeImage() ?? image
    }
    loomSymbolImages.setObject(image, forKey: key)
    return image
}

func telegramLoomRetheme(_ context: inout LoomUIContext, _ presentation: TelegramPresentationTheme) {
    let loomTheme = telegramLoomTheme(presentation)
    context.theme = loomTheme
    context.previewNativeControl = { element, size, scale in
        element.kind == .textField && !LoomRichInputControl.isRich(element) ? LoomInputControl.preview(element, size: size, scale: scale, theme: loomTheme) : nil
    }
}

func telegramLoomTheme(_ presentation: TelegramPresentationTheme) -> LoomTheme {
    let colors = presentation.colors
    let next = TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(colors.grayText.withAlphaComponent(0.5))
    let check = generateCheckSelected(foregroundColor: colors.accent, backgroundColor: colors.underSelectedColor)
    let icons = presentation.icons
    func upright(_ image: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return image }
        ctx.translateBy(x: 0, y: CGFloat(image.height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }
    var named = loomNamedImages(check: check, icons: icons, upright: upright)
    for (name, image) in ChatListLoomLibrary.namedImages(icons: icons, upright: upright) { named[name] = image }
    named["icon.chatListSearchAddPeer"] = { NSImage(resource: .iconSearchFilterAddPeer).precomposed(colors.grayIcon) }
    named["icon.chatListSearchAddPeerActive"] = { NSImage(resource: .iconSearchFilterAddPeer).precomposed(colors.underSelectedColor) }
    named["icon.chatListComposeOptions"] = { icons.chatActions.highlight(color: colors.accent) }
    named["icon.emptyChat"] = { icons.chatEmpty }
    named["icon.emptyChatShowTips"] = { TelegramThemeHooks.shared.image(.iconEmptyShowTips).precomposed(colors.text) }
    named["icon.attachPhotoAccent"] = { TelegramThemeHooks.shared.image(.iconAttachPhoto).precomposed(colors.accent) }
    named["icon.editorDeleteRed"] = { TelegramThemeHooks.shared.image(.iconEditorDelete).precomposed(colors.redUI) }
    named["icon.chatSelectionUnselected"] = { presentation.chat_toggle_unselected }
    named["icon.newsFeedbackHidden"] = { NSImage(named: "menu_eye_slash")?.precomposed(colors.grayIcon) }
    named["icon.newsFeedbackDislike"] = { icons.msg_emoji_dislike }
    named["icon.newsInteresting"] = { NSImage(named: "NewsInteresting")?.precomposed(colors.revealAction_accent_foreground) }
    named["icon.newsNotInterested"] = { NSImage(named: "NewsNotInterested")?.precomposed(.white) }
    named["icon.newsExpanded"] = { NSImage(named: "NewsExpanded")?.precomposed(colors.revealAction_accent_foreground) }
    named["icon.newsCompact"] = { NSImage(named: "NewsCompact")?.precomposed(colors.revealAction_accent_foreground) }
    named["icon.newsThumbPlay"] = { icons.chat_list_thumb_play }
    named["icon.newsMenuExpanded"] = { NSImage(named: "NewsExpanded")?.precomposed(colors.text) }
    named["icon.newsMenuCompact"] = { NSImage(named: "NewsCompact")?.precomposed(colors.text) }
    named["icon.newsMenuInteresting"] = { NSImage(named: "msg_emoji_like")?.precomposed(colors.text) }
    named["icon.newsMenuNotInterested"] = { NSImage(named: "msg_emoji_dislike")?.precomposed(colors.text) }
    named["icon.newsBarForward"] = { TelegramThemeHooks.shared.image(.iconMessageActionPanelForward).precomposed(colors.grayIcon) }
    named["icon.newsBarInteresting"] = { NSImage(named: "msg_emoji_like")?.precomposed(colors.grayIcon) }
    named["icon.newsBarInterestingActive"] = { NSImage(named: "msg_emoji_like")?.precomposed(colors.accent) }
    named["icon.newsBarNotInterested"] = { NSImage(named: "msg_emoji_dislike")?.precomposed(colors.grayIcon) }
    named["icon.newsBarNotInterestedActive"] = { NSImage(named: "msg_emoji_dislike")?.precomposed(colors.redUI) }
    named["icon.newsBarViews"] = { TelegramThemeHooks.shared.image(.iconChannelViews).precomposed(colors.grayIcon) }
    named["icon.newsActionComments"] = { NSImage(named: "Icon_ChannelComments_Bubble")?.precomposed(colors.grayIcon) }
    named["icon.newsActionReactions"] = { NSImage(named: "msg_emoji_heart")?.precomposed(colors.grayIcon) }
    named["icon.newsActionReactionsActive"] = { NSImage(named: "msg_emoji_heart")?.precomposed(colors.redUI) }
    named["icon.newsActionShare"] = { NSImage(named: "menu_share")?.precomposed(colors.grayIcon) }
    named["icon.newsActionViews"] = { NSImage(named: "menu_statistics")?.precomposed(colors.grayIcon) }
    named["icon.newsReactionStar"] = { TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed() }
    named["icon.frozenAccountViolation"] = { NSImage(named: "Icon_FreezeAccount_Option1")?.precomposed(colors.accent) }
    named["icon.frozenAccountReadOnly"] = { NSImage(named: "Icon_FreezeAccount_Option2")?.precomposed(colors.accent) }
    named["icon.frozenAccountAppeal"] = { NSImage(named: "Icon_FreezeAccount_Option3")?.precomposed(colors.accent) }
    named["icon.forumSidebar"] = { NSImage(resource: .iconForumSidebar).precomposed(colors.grayIcon.withAlphaComponent(0.8)) }
    named["icon.appUpdate.white"] = { NSImage(resource: .iconAppUpdate).precomposed(NSColor(0xffffff)) }
    named["icon.appUpdate.black"] = { NSImage(resource: .iconAppUpdate).precomposed(NSColor(0x000000)) }
    named["icon.forumTabs"] = { TelegramThemeHooks.shared.image(.iconForumTabs).precomposed(colors.grayIcon.withAlphaComponent(0.8)) }
    named["icon.forumList"] = { TelegramThemeHooks.shared.image(.iconForumList).precomposed(colors.grayIcon.withAlphaComponent(0.8)) }
    named["icon.joinGroupCall"] = { TelegramThemeHooks.shared.image(.iconJoinGroupCall).precomposed(colors.underSelectedColor) }
    named["icon.chatHeaderDismiss"] = { icons.chat_header_dismiss }
    named["icon.chatAttachCamera"] = { icons.chatAttachCamera }
    named["icon.editAccountCamera"] = { ControlStyle(highlightColor: .white).highlight(image: icons.chatAttachCamera) }
    named["icon.chatHeaderTranslate"] = { icons.chat_header_translate }
    named["icon.chatHeaderTranslateActions"] = { icons.chat_header_translate_actions }
    named["icon.chatHeaderBotSettings"] = { icons.chat_header_bot_settings }
    named["icon.joinGroupCallClose"] = { upright(icons.glass_close) }
    named["icon.groupCallInviteLarge"] = { TelegramThemeHooks.shared.image(.iconGroupCallInviteLarge).precomposed(colors.underSelectedColor) }
    var groupCallInviteMore: CGImage?
    named["icon.groupCallInviteMore"] = {
        if groupCallInviteMore == nil { groupCallInviteMore = inviteLinkMoreIcon(colors.grayIcon) }
        return groupCallInviteMore
    }
    named["icon.affiliateShield"] = { TelegramThemeHooks.shared.image(.iconBotAffiliateShield).precomposed(colors.accent) }
    named["icon.affiliateEye"] = { TelegramThemeHooks.shared.image(.iconBotAffiliateEye).precomposed(colors.accent) }
    named["icon.affiliateThumb"] = { TelegramThemeHooks.shared.image(.iconBotAffiliateThumb).precomposed(colors.accent) }
    named["icon.affiliateStar"] = { TelegramThemeHooks.shared.image(.iconBotAffiliateStar).precomposed(colors.accent) }
    named["icon.affiliateChannel"] = { TelegramThemeHooks.shared.image(.iconBotAffiliateChannel).precomposed(colors.accent) }
    named["icon.affiliateLink"] = { TelegramThemeHooks.shared.image(.iconBotAffiliateLink).precomposed(colors.accent) }
    named["icon.affiliateExpand"] = { TelegramThemeHooks.shared.image(.iconAffiliateExpand).precomposed(colors.accent) }
    named["icon.affiliateNext"] = { icons.generalNext }
    named["icon.widgetCarouselPrevious"] = { TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(colors.text, flipHorizontal: true) }
    named["icon.widgetCarouselNext"] = { TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(colors.text) }
    named["icon.authPhoneCountryNext"] = { TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(colors.grayIcon) }
    named["icon.calendarYearChevron"] = { TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(colors.accent) }
    named["icon.calendarBack"] = { icons.calendarBack }
    named["icon.calendarBackDisabled"] = { icons.calendarBackDisabled }
    named["icon.calendarNext"] = { icons.calendarNext }
    named["icon.calendarNextDisabled"] = { icons.calendarNextDisabled }
    named["icon.calendarSearchMonth"] = { CalendarSearchLoomLibrary.chevron(size: NSMakeSize(6, 10), color: colors.accent, mirror: false) }
    named["icon.calendarSearchPrevious"] = { CalendarSearchLoomLibrary.chevron(size: NSMakeSize(8, 14), color: colors.accent, mirror: true) }
    named["icon.calendarSearchPreviousDisabled"] = { CalendarSearchLoomLibrary.chevron(size: NSMakeSize(8, 14), color: colors.grayText, mirror: true) }
    named["icon.calendarSearchNext"] = { CalendarSearchLoomLibrary.chevron(size: NSMakeSize(8, 14), color: colors.accent, mirror: false) }
    named["icon.calendarSearchNextDisabled"] = { CalendarSearchLoomLibrary.chevron(size: NSMakeSize(8, 14), color: colors.grayText, mirror: false) }
    named["icon.quickSwitcherAddAccount"] = { upright(icons.account_add_account) }
    named["icon.quickSwitcherAddAccountActive"] = { upright(TelegramThemeHooks.shared.image(.iconAccountAddAccount).precomposed(colors.underSelectedColor, flipVertical: true)) }
    var affiliateLinkBadge: CGImage?
    named["icon.affiliateLinkBadge"] = {
        if affiliateLinkBadge == nil {
            affiliateLinkBadge = AffiliateLoomLibrary.linkBadge(background: colors.background, accent: colors.accent, foreground: colors.underSelectedColor)
        }
        return affiliateLinkBadge
    }
    named["icon.invitePrivacyLink"] = { TelegramThemeHooks.shared.image(.iconExportedInvitationLink).precomposed(colors.underSelectedColor) }
    named["icon.usernameExpired"] = { TelegramThemeHooks.shared.image(.iconExportedInvitationExpired).precomposed(.white) }
    named["icon.themePreviewShare"] = { TelegramThemeHooks.shared.image(.iconShareStickerPack).precomposed(colors.text) }
    named["icon.themePreviewChecked"] = { ThemePreviewLoomLibrary.checkboxImage(selected: true) }
    named["icon.themePreviewUnchecked"] = { ThemePreviewLoomLibrary.checkboxImage(selected: false) }
    named["icon.storySearchShare"] = { TelegramThemeHooks.shared.image(.iconStoryShare).precomposed(colors.accent) }
    named["icon.storySearchViews"] = { TelegramThemeHooks.shared.image(.iconChannelViews).precomposed(.white) }
    named["icon.storySearchCloseFriends"] = { TelegramThemeHooks.shared.image(.iconPeerStoryCloseFriends).precomposed(.white) }
    named["icon.storySearchContacts"] = { TelegramThemeHooks.shared.image(.iconPeerStoryContacts).precomposed(.white) }
    named["icon.storySearchSelectedContacts"] = { TelegramThemeHooks.shared.image(.iconPeerStorySomeUsers).precomposed(.white) }
    named["icon.storySearchLivePhoto"] = { icons.livePhotoBadge }
    named["icon.peerMediaEmpty"] = { icons.mediaEmptyShared }
    named["icon.storySearchPin"] = { icons.locationPin }
    if #available(macOS 11.0, *) {
        named["icon.shortcutLibraryPinned"] = {
            NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .regular))?.precomposed(colors.accent)
        }
        named["icon.shortcutLibraryMore"] = {
            NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))?.precomposed(colors.grayIcon)
        }
        for (name, symbol) in [("automationSchedule", "clock.fill"), ("automationWatch", "bell.fill"), ("automationPaused", "pause.fill"),
                               ("taskFinished", "checkmark"), ("taskFailed", "xmark"), ("taskStopped", "stop.fill")] {
            var image: CGImage?
            named["icon." + name] = {
                if image == nil {
                    image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .bold))?.precomposed(colors.underSelectedColor)
                }
                return image
            }
        }
    }
    var aiLogo: CGImage?
    named["ai.logo"] = {
        if aiLogo == nil {
            aiLogo = AIAssistantArtwork.dictatorLogo(size: 84) ?? AIAssistantArtwork.badge(size: 84)
        }
        return aiLogo
    }
    var aiOptionBadge: CGImage?
    for symbol in ["bubble.left.and.text.bubble.right", "checkmark.shield", "macwindow", "waveform"] {
        let name = "symbol:\(symbol):18:accent"
        named[name] = {
            if #available(macOS 11.0, *), let image = loomSymbolImage(name, colors: colors) {
                return image
            }
            if aiOptionBadge == nil {
                aiOptionBadge = AIAssistantArtwork.badge(size: 18)
            }
            return aiOptionBadge
        }
    }
    named["icon.premiumGiftingPerkNext"] = { icons.premium_boarding_feature_next }
    named["icon.giftUnique"] = { TelegramThemeHooks.shared.image(.iconNFTUnique).precomposed(colors.accent) }
    named["icon.giftTransferable"] = { TelegramThemeHooks.shared.image(.iconNFTTransferable).precomposed(colors.accent) }
    named["icon.giftTradable"] = { TelegramThemeHooks.shared.image(.iconNFTTradable).precomposed(colors.accent) }
    named["icon.folderShareCreate"] = { loomRowsFlipped(icons.group_invite_via_link) }
    named["icon.folderShareLink"] = { loomRowsFlipped(icons.folder_invite_link) }
    named["icon.folderShareRevokedLink"] = { loomRowsFlipped(icons.folder_invite_link_revoked) }
    named["icon.stickersRemove"] = { icons.stickersRemove }
    named["icon.businessLinksAdd"] = { TelegramThemeHooks.shared.image(.iconBusinessLinksAdd).precomposed(colors.accent) }
    named["icon.businessLink"] = {
        generateImage(NSMakeSize(30, 30), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(colors.accent.cgColor)
            ctx.fillEllipse(in: size.bounds)
            let image = TelegramThemeHooks.shared.image(.iconExportedInvitationLink).precomposed(colors.underSelectedColor)
            ctx.draw(image, in: size.bounds.focus(image.backingSize))
        })
    }
    var inviteLinkMore: CGImage?
    named["icon.inviteLinkMore"] = {
        if inviteLinkMore == nil { inviteLinkMore = inviteLinkMoreIcon(colors.grayIcon.darker()) }
        return inviteLinkMore
    }
    var inviteLinkMoreActive: CGImage?
    named["icon.inviteLinkMoreActive"] = {
        if inviteLinkMoreActive == nil { inviteLinkMoreActive = inviteLinkMoreIcon(colors.grayIcon.darker().highlighted) }
        return inviteLinkMoreActive
    }
    named["icon.inviteLinkGlyph"] = { TelegramThemeHooks.shared.image(.iconExportedInvitationLink).precomposed(.white) }
    named["icon.inviteLinkAccentGlyph"] = {
        TelegramThemeHooks.shared.image(.iconExportedInvitationLink).precomposed(colors.underSelectedColor.lightness < 0.5 ? .black : .white)
    }
    var inviteLinkRowMore: CGImage?
    named["icon.inviteLinkRowMore"] = {
        if inviteLinkRowMore == nil { inviteLinkRowMore = inviteLinkMoreIcon(colors.grayIcon, size: 25) }
        return inviteLinkRowMore
    }
    named["icon.inviteLinkSubscription"] = { NSImage(named: "Icon_InviteLink_Subscription")?.precomposed() }
    named["icon.glassClose"] = { icons.glass_close }
    named["icon.passcodeLogin"] = { icons.passcodeLogin }
    named["icon.passcodeTouchId"] = { NSImage(cgImage: icons.passcodeTouchId, size: NSMakeSize(16, 16)).precomposed() }
    named["icon.starReactionCount"] = { TelegramThemeHooks.shared.image(.iconPeerPremium).precomposed(.white, zoom: 0.875) }
    named["icon.starReactionPreview"] = { NSImage(named: "star_small")?.precomposed(.white) }
    named["icon.starReactionAnonymous"] = { icons.chat_hidden_author }
    named["icon.starsPurchaseSubscription"] = { icons.avatar_star_badge_large_gray }
    named["icon.starsPurchaseSpeckle"] = { TelegramThemeHooks.shared.image(.textSpeckleNormal).precomposed() }
    named["icon.doubleChevron"] = { TelegramThemeHooks.shared.image(.iconDoubleChevron).precomposed(colors.grayIcon) }
    named["icon.giftRibbon"] = { TelegramThemeHooks.shared.image(.giftRibbon).precomposed() }
    named["icon.giftHidden"] = { TelegramThemeHooks.shared.image(.menuEyeSlash).precomposed(NSColor.white) }
    named["icon.mediaSensitive"] = { TelegramThemeHooks.shared.image(.iconMediaSensitiveContent).precomposed(NSColor.white) }
    named["icon.giftPinned"] = { TelegramThemeHooks.shared.image(.iconChatListPinned).precomposed(.white) }
    named["icon.giftLock"] = { TelegramThemeHooks.shared.image(.iconStarGiftLock).precomposed(colors.redUI) }
    named["icon.emojiLock"] = { TelegramThemeHooks.shared.image(.iconEmojiLock).precomposed(colors.text) }
    named["icon.menuLock"] = { TelegramThemeHooks.shared.image(.iconEmojiLock).precomposed(colors.grayText.withAlphaComponent(0.75)) }
    named["icon.giftTon"] = { TelegramThemeHooks.shared.image(.iconTonCurrency).precomposed(.white) }
    var storyStealthModeArtwork: CGImage?
    named["icon.storyStealthMode"] = {
        if storyStealthModeArtwork == nil {
            storyStealthModeArtwork = TelegramThemeHooks.shared.image(.iconStoryStealthMode).precomposed()
        }
        return storyStealthModeArtwork
    }
    var storyStealthModeRewind5: CGImage?
    named["icon.storyStealthModeRewind5"] = {
        if storyStealthModeRewind5 == nil {
            storyStealthModeRewind5 = TelegramThemeHooks.shared.image(.iconStoryStealthModeRewind5).precomposed(colors.accent)
        }
        return storyStealthModeRewind5
    }
    var storyStealthModeRewind25: CGImage?
    named["icon.storyStealthModeRewind25"] = {
        if storyStealthModeRewind25 == nil {
            storyStealthModeRewind25 = TelegramThemeHooks.shared.image(.iconStoryStealthModeRewind25).precomposed(colors.accent)
        }
        return storyStealthModeRewind25
    }
    named["icon.selfAuctionArrow"] = { TelegramThemeHooks.shared.image(.iconAuctionPreviewArrow).precomposed(colors.grayIcon) }
    named["icon.selfAuctionWhiteChevron"] = { NSImage(named: "Icon_GeneralNext")?.precomposed(.white.withAlphaComponent(0.8)) }
    named["icon.selfAuctionLinkChevron"] = { NSImage(named: "Icon_GeneralNext")?.precomposed(colors.link) }
    named["icon.bidInline"] = { NSImage(named: "Icon_Bid_Inline")?.precomposed(colors.underSelectedColor) }
    named["icon.galleryShare"] = { icons.galleryShare }
    named["icon.galleryShareDim"] = { NSImage(cgImage: icons.galleryShare, size: icons.galleryShare.backingSize).precomposed(NSColor.white.withAlphaComponent(0.7)) }
    named["icon.galleryMore"] = { icons.galleryMore }
    named["icon.galleryMoreDim"] = { NSImage(cgImage: icons.galleryMore, size: icons.galleryMore.backingSize).precomposed(NSColor.white.withAlphaComponent(0.7)) }
    named["icon.galleryZoomIn"] = { icons.galleryZoomIn }
    named["icon.galleryZoomInDim"] = { NSImage(cgImage: icons.galleryZoomIn, size: icons.galleryZoomIn.backingSize).precomposed(NSColor.white.withAlphaComponent(0.7)) }
    named["icon.galleryZoomOut"] = { icons.galleryZoomOut }
    named["icon.galleryZoomOutDim"] = { NSImage(cgImage: icons.galleryZoomOut, size: icons.galleryZoomOut.backingSize).precomposed(NSColor.white.withAlphaComponent(0.7)) }
    named["icon.galleryRotate"] = { icons.galleryRotate }
    named["icon.galleryRotateDim"] = { NSImage(cgImage: icons.galleryRotate, size: icons.galleryRotate.backingSize).precomposed(NSColor.white.withAlphaComponent(0.7)) }
    named["icon.galleryFastSave"] = { icons.galleryFastSave }
    named["icon.galleryFastSaveDim"] = { NSImage(cgImage: icons.galleryFastSave, size: icons.galleryFastSave.backingSize).precomposed(NSColor.white.withAlphaComponent(0.7)) }
    named["icon.recentLogs"] = { TelegramThemeHooks.shared.image(.iconRecentLogs).precomposed(colors.grayIcon) }
    named["icon.channelPromoInfo"] = { TelegramThemeHooks.shared.image(.iconChannelPromoInfo).precomposed(colors.text) }
    named["icon.pipClose"] = { TelegramThemeHooks.shared.image(.iconPipClose).precomposed(colors.text) }
    named["icon.videoPlayerPlay"] = { icons.videoPlayerPlay }
    named["icon.videoPlayerPause"] = { icons.videoPlayerPause }
    named["icon.videoPlayerRewind15Forward"] = { icons.videoPlayerRewind15Forward }
    named["icon.videoPlayerRewind15Backward"] = { icons.videoPlayerRewind15Backward }
    named["icon.videoPlayerVolume"] = { icons.videoPlayerVolume }
    named["icon.videoPlayerVolumeOff"] = { icons.videoPlayerVolumeOff }
    named["icon.videoPlayerPIPIn"] = { icons.videoPlayerPIPIn }
    named["icon.videoPlayerPIPOut"] = { icons.videoPlayerPIPOut }
    named["icon.videoPlayerEnterFullScreen"] = { icons.videoPlayerEnterFullScreen }
    named["icon.videoPlayerExitFullScreen"] = { icons.videoPlayerExitFullScreen }
    named["icon.videoPlayerClose"] = { icons.videoPlayerClose }
    named["icon.galleryPipPlay"] = { icons.gallery_pip_play }
    named["icon.galleryPipPause"] = { icons.gallery_pip_pause }
    named["icon.galleryPipMuted"] = { icons.gallery_pip_muted }
    named["icon.galleryPipUnmuted"] = { icons.gallery_pip_unmuted }
    named["icon.galleryPipOut"] = { icons.gallery_pip_out }
    named["icon.galleryPipClose"] = { icons.gallery_pip_close }
    named["icon.videoQualityAuto"] = { NSImage(named: "Icon_VideoSettings_Auto")?.precomposed(.white) }
    named["icon.videoQualityHD"] = { NSImage(named: "Icon_VideoSettings_HD")?.precomposed(.white) }
    named["icon.videoQualitySD"] = { NSImage(named: "Icon_VideoSettings_SD")?.precomposed(.white) }
    named["icon.videoAdInfo"] = { NSImage(named: "Icon_Search_Ad")?.precomposed(.white) }
    named["icon.videoAdClose"] = { NSImage(named: "Icon_StoryClose")?.precomposed(.white) }
    var videoPlayerScrubber: CGImage?
    named["icon.videoPlayerScrubber"] = {
        if videoPlayerScrubber == nil {
            videoPlayerScrubber = generateImage(NSMakeSize(8, 8), contextGenerator: { size, ctx in
                let rect = CGRect(origin: .zero, size: size)
                ctx.clear(rect)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: rect)
            })
        }
        return videoPlayerScrubber
    }
    named["icon.pipCloseWhite"] = { TelegramThemeHooks.shared.image(.iconPipClose).precomposed(.white) }
    named["icon.pipCloseBlack"] = { TelegramThemeHooks.shared.image(.iconPipClose).precomposed(.black) }
    named["icon.premiumLock"] = { TelegramThemeHooks.shared.image(.iconPremiumLock).precomposed(colors.underSelectedColor) }
    named["icon.giftTransferChevron"] = { TelegramThemeHooks.shared.image(.iconAffiliateChevron).precomposed(colors.grayIcon.withAlphaComponent(0.8)) }
    named["icon.registerAddPhoto"] = { TelegramThemeHooks.shared.image(.iconRegisterAddPhoto).precomposed(colors.underSelectedColor) }
    named["icon.userTag"] = { TelegramThemeHooks.shared.image(.iconUserTag).precomposed(.white) }
    named["icon.userTagMessageBubble"] = { TelegramThemeHooks.shared.image(.iconUserTagMessageBubble).precomposed(colors.grayBackground) }
    named["icon.userTagMessageContent"] = { TelegramThemeHooks.shared.image(.iconUserTagMessageContent).precomposed() }
    for brand in ["unknown", "visa", "mastercard", "amex", "diners", "discover", "jcb"] {
        named["icon.paymentCard." + brand] = { NSImage(named: NSImage.Name("stp_card_" + brand))?.precomposed() }
    }
    named["icon.affiliatePersonSmall"] = { TelegramThemeHooks.shared.image(.iconAffiliatePersonSmall).precomposed(colors.underSelectedColor) }
    named["icon.chatActionsWhite"] = { TelegramThemeHooks.shared.image(.iconChatActions).precomposed(.white) }
    named["icon.chatActionsText"] = { TelegramThemeHooks.shared.image(.iconChatActions).precomposed(colors.text) }
    named["icon.chatActionsAccent"] = { TelegramThemeHooks.shared.image(.iconChatActions).precomposed(colors.accent) }
    named["icon.storyMediaPin"] = { icons.chatSwiping_pin }
    named["icon.storyMediaDelete"] = { TelegramThemeHooks.shared.image(.iconMessageActionPanelDelete).precomposed(colors.text) }
    named["icon.messageActionForward"] = { TelegramThemeHooks.shared.image(.iconMessageActionPanelForward).precomposed(colors.text) }
    named["icon.storyMediaPinned"] = { TelegramThemeHooks.shared.image(.iconPeerStoryPinned).precomposed(.white) }
    named["icon.avatarStarBadgeLarge"] = { icons.avatar_star_badge_large_gray }
    named["icon.starTxAnonymous"] = { TelegramThemeHooks.shared.image(.iconStarTransactionAnonymous).precomposed() }
    named["icon.starTxAppStore"] = { TelegramThemeHooks.shared.image(.iconStarTransactionPreviewAppStore).precomposed() }
    named["icon.starTxFragment"] = { TelegramThemeHooks.shared.image(.iconStarTransactionPreviewFragment).precomposed() }
    named["icon.starTxAndroid"] = { TelegramThemeHooks.shared.image(.iconStarTransactionPreviewAndroid).precomposed() }
    named["icon.starTxPremiumBot"] = { TelegramThemeHooks.shared.image(.iconStarTransactionPreviewPremiumBot).precomposed() }
    named["icon.starTxUnknown"] = { TelegramThemeHooks.shared.image(.iconStarTransactionPreviewUnknown).precomposed() }
    named["icon.starTxPaidBroadcast"] = { TelegramThemeHooks.shared.image(.iconStarTransactionRowPaidBroadcast).precomposed() }
    named["icon.contactPhotoChevron"] = { TelegramThemeHooks.shared.image(.iconContactPhotoChevron).precomposed(colors.grayIcon) }
    var fragmentAdsIcons: [String: CGImage] = [:]
    func cachedFragmentAdsIcon(_ key: String, _ build: @escaping () -> CGImage) -> () -> CGImage? {
        {
            if let image = fragmentAdsIcons[key] { return image }
            let image = build()
            fragmentAdsIcons[key] = image
            return image
        }
    }
    named["icon.fragmentAdsLogo"] = cachedFragmentAdsIcon("logo") { TelegramThemeHooks.shared.image(.iconFragmentAdsLogo).precomposed(colors.underSelectedColor) }
    named["icon.fragmentAdsLock"] = cachedFragmentAdsIcon("lock") { NSImage(resource: .iconFragmentLock).precomposed(colors.accent) }
    named["icon.fragmentAdsRevenue"] = cachedFragmentAdsIcon("revenue") { NSImage(resource: .iconFragmentSplitRevenue).precomposed(colors.accent) }
    named["icon.fragmentAdsRemoval"] = cachedFragmentAdsIcon("removal") { TelegramThemeHooks.shared.image(.iconFragmentNoAds).precomposed(colors.accent) }
    named["icon.fragmentAdsMore"] = cachedFragmentAdsIcon("more") { TelegramThemeHooks.shared.image(.iconChatActionsActive).precomposed(colors.grayIcon) }
    named["icon.fragmentWithdrawLock"] = cachedFragmentAdsIcon("balance-lock") { NSImage(resource: .iconFragmentLock).precomposed(colors.underSelectedColor) }
    named["icon.fragmentAffiliate"] = cachedFragmentAdsIcon("affiliate") { TelegramThemeHooks.shared.image(.iconAffiliateEarnStars).precomposed() }
    named["icon.fragmentTransactionStars"] = cachedFragmentAdsIcon("transaction-stars") { TelegramThemeHooks.shared.image(.iconStarTransactionRowStars).precomposed() }
    named["icon.fragmentTransactionAndroid"] = cachedFragmentAdsIcon("transaction-android") { TelegramThemeHooks.shared.image(.iconStarTransactionRowAndroid).precomposed() }
    named["icon.fragmentTransactionPremiumBot"] = cachedFragmentAdsIcon("transaction-premium") { TelegramThemeHooks.shared.image(.iconStarTransactionRowPremiumBot).precomposed() }
    named["icon.fragmentTransactionBroadcast"] = cachedFragmentAdsIcon("transaction-broadcast") { TelegramThemeHooks.shared.image(.iconStarTransactionRowPaidBroadcast).precomposed() }
    named["icon.fragmentTransactionFragment"] = cachedFragmentAdsIcon("transaction-fragment") { TelegramThemeHooks.shared.image(.iconStarTransactionRowFragment).precomposed() }
    named["icon.affiliateChevron"] = { TelegramThemeHooks.shared.image(.iconAffiliateChevron).precomposed(colors.grayIcon) }
    var affiliateBadge: CGImage?
    named["icon.affiliateBadge"] = {
        if affiliateBadge == nil {
            affiliateBadge = AffiliateProgramLoomLibrary.badge(background: colors.background)
        }
        return affiliateBadge
    }
    var ageVerificationBadge: CGImage?
    named["icon.ageVerification"] = {
        if ageVerificationBadge == nil {
            ageVerificationBadge = VerifyAgeLoomLibrary.badge(accent: colors.accent, foreground: colors.underSelectedColor)
        }
        return ageVerificationBadge
    }
    let levelOn = CallSettingsLoom.levelBar(colors.accent), levelOff = CallSettingsLoom.levelBar(colors.grayUI)
    named["icon.callLevelOn"] = { levelOn }
    named["icon.callLevelOff"] = { levelOff }
    let peerCheck = TelegramThemeHooks.shared.image(.iconUsernameAvailability).precomposed(colors.accent)
    named["icon.peerCheck"] = { peerCheck }
    named["icon.peerVerified"] = { icons.verifyDialog }
    named["icon.premiumRequiredForward"] = { icons.premium_required_forward }
    named["icon.callOutgoing"] = { upright(icons.callOutgoing) }
    named["icon.createPhoneCall"] = { upright(TelegramThemeHooks.shared.image(.iconCreatePhoneCall).precomposed(colors.accent, flipVertical: true)) }
    named["icon.callStar"] = { TelegramThemeHooks.shared.image(.iconCallStar).precomposed(colors.accent) }
    named["icon.callStarHighlighted"] = { TelegramThemeHooks.shared.image(.iconCallStarHighlighted).precomposed(colors.accent) }
    named["icon.peerVerifiedActive"] = { icons.verifyDialogActive }
    named["icon.peerScam"] = { icons.scam }
    named["icon.peerScamActive"] = { icons.scamActive }
    named["icon.peerFake"] = { icons.fake }
    named["icon.peerFakeActive"] = { icons.fakeActive }
    var premium: CGImage?, premiumActive: CGImage?
    named["icon.peerPremium"] = {
        if premium == nil { premium = generatePremium(false, color: colors.accent, small: true) }
        return premium
    }
    named["icon.peerPremiumActive"] = {
        if premiumActive == nil { premiumActive = generatePremium(false, color: colors.listSelectionText, small: true) }
        return premiumActive
    }
    named["icon.dictatorClose"] = { NSImage(named: "Icon_Pip_Close")?.precomposed(colors.text) }
    named["icon.modalClose"] = { NSImage(named: "Icon_Pip_Close")?.precomposed(colors.text) }
    var newBadge: CGImage?
    named["icon.newBadge"] = {
        if newBadge == nil { newBadge = generateTextIcon_NewBadge(bgColor: colors.accent, textColor: colors.underSelectedColor) }
        return newBadge
    }
    named["icon.personalChannelOff"] = { TelegramThemeHooks.shared.image(.iconPersonalChannelOff).precomposed(colors.accent) }
    named["icon.starInfoGift"] = { TelegramThemeHooks.shared.image(.iconStarInfoGift).precomposed(colors.text) }
    named["icon.starInfoBot"] = { TelegramThemeHooks.shared.image(.iconStarInfoBot).precomposed(colors.text) }
    named["icon.starInfoLock"] = { TelegramThemeHooks.shared.image(.iconStarInfoLock).precomposed(colors.text) }
    named["icon.starInfoCash"] = { TelegramThemeHooks.shared.image(.iconStarInfoCash).precomposed(colors.text) }
    named["icon.auctionTopBidders"] = { TelegramThemeHooks.shared.image(.iconAuctionInfoOption1).precomposed(colors.accent) }
    named["icon.auctionBidCarryover"] = { TelegramThemeHooks.shared.image(.iconAuctionInfoOption2).precomposed(colors.accent) }
    named["icon.auctionMissedBidders"] = { TelegramThemeHooks.shared.image(.iconAuctionInfoOption3).precomposed(colors.accent) }
    named["icon.starShowMore"] = { TelegramThemeHooks.shared.image(.iconHorizontalChevron).precomposed(colors.accent) }
    named["icon.giftStars"] = { NSImage(named: "Icon_Gift_Stars")?.precomposed(colors.accent) }
    named["icon.affiliateEarnStars"] = { TelegramThemeHooks.shared.image(.iconAffiliateEarnStars).precomposed() }
    named["icon.starTxStars"] = { TelegramThemeHooks.shared.image(.iconStarTransactionRowStars).precomposed() }
    named["icon.starTxRowFragment"] = { TelegramThemeHooks.shared.image(.iconStarTransactionRowFragment).precomposed() }
    named["icon.starTxRowAndroid"] = { TelegramThemeHooks.shared.image(.iconStarTransactionRowAndroid).precomposed() }
    named["icon.starTxRowPremiumBot"] = { TelegramThemeHooks.shared.image(.iconStarTransactionRowPremiumBot).precomposed() }
    var fragmentMonetizationIcon: CGImage?
    named["icon.fragmentMonetization"] = {
        if let fragmentMonetizationIcon { return fragmentMonetizationIcon }
        let icon = NSImage(resource: .iconFragmentMonetization).precomposed(colors.underSelectedColor)
        fragmentMonetizationIcon = icon
        return icon
    }
    named["icon.fragmentAds"] = { NSImage(resource: .iconFragmentAds).precomposed(colors.accent) }
    named["icon.fragmentSplitRevenue"] = { NSImage(resource: .iconFragmentSplitRevenue).precomposed(colors.accent) }
    named["icon.fragmentTonPayment"] = { NSImage(resource: .iconFragmentTonPayment).precomposed(colors.accent) }
    named["icon.starsWithdrawLock"] = { NSImage(resource: .iconFragmentLock).precomposed(colors.underSelectedColor) }
    named["icon.starsTransactionAppStore"] = { TelegramThemeHooks.shared.image(.iconStarTransactionRowStars).precomposed() }
    named["icon.starsTransactionFragment"] = { TelegramThemeHooks.shared.image(.iconStarTransactionRowFragment).precomposed() }
    named["icon.starsTransactionPlayMarket"] = { TelegramThemeHooks.shared.image(.iconStarTransactionRowAndroid).precomposed() }
    named["icon.starsTransactionPremiumBot"] = { TelegramThemeHooks.shared.image(.iconStarTransactionRowPremiumBot).precomposed() }
    named["icon.starsTransactionPaidBroadcast"] = { TelegramThemeHooks.shared.image(.iconStarTransactionRowPaidBroadcast).precomposed() }
    let monochrome = colors.parent.isMonochrome
    var notifyIcons: [String: CGImage] = [:]
    for (key, image) in [("privateChats", TelegramThemeImage.iconSettingsNotifyPrivateChats), ("groupChats", .iconSettingsNotifyGroupChats), ("channels", .iconSettingsNotifyChannels), ("stories", .iconSettingsNotifyStories), ("reactions", .iconSettingsNotifyReactions)] {
        named["icon.notify." + key] = {
            if let cached = notifyIcons[key] { return cached }
            let generated = generateSettingsIcon(TelegramThemeHooks.shared.image(image).precomposed(flipVertical: true))
            guard let icon = loomRowsFlipped(monochrome ? monochromeIcon(generated) : generated) else { return nil }
            notifyIcons[key] = icon
            return icon
        }
    }
    for (name, image) in NetworkUsageLoomImages.named(presentation, flipRows: loomRowsFlipped) {
        named[name] = image
    }
    for (name, image) in StorageUsageLoomImages.named(presentation, flipRows: loomRowsFlipped) {
        named[name] = image
    }
    for (name, image) in PrivacySecurityLoomImages.named(presentation, flipRows: loomRowsFlipped) {
        named[name] = image
    }
    named["icon.smallChevronUp"] = { TelegramThemeHooks.shared.image(.iconSmallChevronUp).precomposed(colors.text) }
    named["icon.smallChevronDown"] = { TelegramThemeHooks.shared.image(.iconSmallChevronDown).precomposed(colors.text) }
    named["icon.replyGroup"] = { NSImage(named: "Icon_Reply_Group")?.precomposed(colors.text) }
    named["icon.messageSentFailed"] = { TelegramThemeHooks.shared.image(.iconMessageSentFailed).precomposed() }
    named["icon.sentFailed"] = { icons.sentFailed }
    named["icon.premiumLimitChats"] = { TelegramThemeHooks.shared.image(.iconPremiumLimitChats).precomposed(.white) }
    named["icon.premiumLimitLink"] = { TelegramThemeHooks.shared.image(.iconPremiumLimitLink).precomposed(.white) }
    named["icon.quote"] = { NSImage(named: "Icon_Quote")?.precomposed(flipVertical: false) }
    named["icon.copyCode"] = { NSImage(named: "Icon_CopyCode")?.precomposed(flipVertical: false) }
    named["icon.storyViewersClose"] = { TelegramThemeHooks.shared.image(.iconChatActionClose).precomposed(colors.text) }
    named["icon.storyViewersSort"] = { TelegramThemeHooks.shared.image(.iconStoryViewersFilter).precomposed(colors.text) }
    named["icon.storyViewers.view"] = { presentation.icons.story_view_read }
    named["icon.storyViewers.repost"] = { TelegramThemeHooks.shared.image(.iconStoryRepostFrom).precomposed(colors.greenUI) }
    named["icon.storyViewers.forward"] = { TelegramThemeHooks.shared.image(.iconStoryForwarded).precomposed(colors.greenUI) }
    named["icon.storyViewers.like"] = { NSImage(named: "Icon_StoryLike_Holder")?.precomposed(colors.redUI) }
    named["icon.newStyleAi"] = { NSImage(named: "Icon_NewStyle_Ai")?.precomposed(colors.grayIcon, flipVertical: false) }
    named["icon.translateTabTranslate"] = { NSImage(named: "Icon_InputTranslate_Translate")?.precomposed(colors.text) }
    named["icon.translateTabTranslateInactive"] = { NSImage(named: "Icon_InputTranslate_Translate")?.precomposed(colors.grayIcon) }
    named["icon.translateTabStyle"] = { NSImage(named: "Icon_InputTranslate_Style")?.precomposed(colors.text) }
    named["icon.translateTabStyleInactive"] = { NSImage(named: "Icon_InputTranslate_Style")?.precomposed(colors.grayIcon) }
    named["icon.translateTabFix"] = { NSImage(named: "Icon_InputTranslate_Fix")?.precomposed(colors.text) }
    named["icon.translateTabFixInactive"] = { NSImage(named: "Icon_InputTranslate_Fix")?.precomposed(colors.grayIcon) }
    named["icon.aiEditorPromptActive"] = { NSImage(named: "Icon_AiEditor_Prompt")?.precomposed(colors.accent) }
    named["icon.aiEditorPromptInactive"] = { NSImage(named: "Icon_AiEditor_Prompt")?.precomposed(colors.grayIcon) }
    named["icon.newStyleCreate"] = { NSImage(named: "Icon_NewStyle_Create")?.precomposed(colors.grayText) }
    named["icon.translateCopy"] = { TelegramThemeHooks.shared.image(.iconCopyLink).precomposed(colors.accent) }
    var translateChevron: CGImage?
    named["icon.translateChevron"] = {
        if let translateChevron { return translateChevron }
        let chevronIcon = TelegramThemeHooks.shared.image(.iconSmallChevronDown).precomposed(colors.accent, flipVertical: false)
        let image = generateImage(NSMakeSize(16, 16), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(colors.accent.withAlphaComponent(0.2).cgColor)
            ctx.fillEllipse(in: size.bounds)
            ctx.draw(chevronIcon, in: size.bounds.focus(chevronIcon.backingSize))
        })
        translateChevron = image
        return image
    }
    var translateEmojifyOn: CGImage?, translateEmojifyOff: CGImage?
    named["icon.translateEmojifyOn"] = {
        if let translateEmojifyOn { return translateEmojifyOn }
        let image = generateImage(NSMakeSize(17, 17), rotatedContext: { size, ctx in
            ctx.clear(size.bounds)
            ctx.round(size, size.width / 2)
            ctx.setFillColor(colors.accent.cgColor)
            ctx.fill(size.bounds)
            ctx.setStrokeColor(colors.underSelectedColor.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.move(to: NSMakePoint(5, 9))
            ctx.addLine(to: NSMakePoint(7.5, 12))
            ctx.addLine(to: NSMakePoint(13, 6.5))
            ctx.strokePath()
        })
        translateEmojifyOn = image
        return image
    }
    named["icon.translateEmojifyOff"] = {
        if let translateEmojifyOff { return translateEmojifyOff }
        let image = generateImage(NSMakeSize(17, 17), rotatedContext: { size, ctx in
            ctx.clear(size.bounds)
            ctx.setStrokeColor(colors.grayIcon.withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: size.bounds.insetBy(dx: 0.75, dy: 0.75))
        })
        translateEmojifyOff = image
        return image
    }
    var translateX50Badge: CGImage?
    named["icon.translateX50Badge"] = {
        if let translateX50Badge { return translateX50Badge }
        let attr = NSAttributedString(string: "X50", attributes: [.font: NSFont.bold(.small), .foregroundColor: colors.accent])
        let line = CTLineCreateWithAttributedString(attr)
        let textBounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        let badgeSize = NSMakeSize(ceil(textBounds.width) + 10, ceil(textBounds.height) + 6)
        let image = generateImage(badgeSize, contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(NSColor.white.cgColor)
            let path = CGPath(roundedRect: size.bounds, cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setAllowsFontSubpixelPositioning(true)
            ctx.setShouldSubpixelPositionFonts(true)
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.textPosition = CGPoint(x: (size.width - textBounds.width) / 2 - textBounds.origin.x, y: (size.height - textBounds.height) / 2 - textBounds.origin.y)
            CTLineDraw(line, ctx)
        })
        translateX50Badge = image
        return image
    }
    named["icon.eyeOn"] = { TelegramThemeHooks.shared.image(.iconEyeOn).precomposed(colors.accent) }
    named["icon.eyeOff"] = { TelegramThemeHooks.shared.image(.iconEyeOff).precomposed(colors.accent) }
    named["icon.authEyeOn"] = { NSImage(named: "Icon_Eye_On")?.precomposed(colors.grayIcon) }
    named["icon.authEyeOff"] = { NSImage(named: "Icon_Eye_Off")?.precomposed(colors.grayIcon) }
    named["icon.authProxyEnable"] = { icons.proxyEnable.highlight(color: colors.text) }
    named["icon.authProxyEnabled"] = { icons.proxyEnabled.highlight(color: colors.text) }
    named["icon.authProxyState"] = { icons.proxyState.highlight(color: colors.text) }
    named["icon.navigationBack"] = { NSImage(named: "Icon_NavigationBack")?.precomposed(colors.text, flipVertical: false) }
    named["icon.menuMore"] = { NSImage(named: "Icon_Menu_More")?.precomposed(colors.text, flipVertical: false) }
    named["icon.menuSelected"] = { NSImage(named: "Icon_Menu_Selected")?.precomposed(colors.text, flipVertical: false) }
    named["icon.walletTransactionGram"] = { NSImage(named: "Wallet_TransactionGram")?.precomposed() }
    named["icon.communityPendingRequests"] = { TelegramThemeHooks.shared.image(.iconCommunityPendingRequests).precomposed() }
    named["icon.communityHidden"] = { generateCommunityHiddenIcon(backgroundColor: colors.background, iconColor: colors.grayIcon) }
    named["icon.communityAddChat"] = { CommunityListLoomLibrary.addChatIcon(colors.underSelectedColor) }
    named["icon.communityPreviewStars"] = { NSImage(named: XTR_ICON)?.precomposed(colors.grayText) }
    named["icon.pollAttach"] = { TelegramThemeHooks.shared.image(.iconChatAttach).precomposed(colors.grayIcon) }
    named["icon.customEmojiSmall"] = { TelegramThemeHooks.shared.image(.iconCustomEmojiSmall).precomposed(colors.grayIcon) }
    named["icon.poll.eye"] = { NSImage(named: "Icon_Poll_eye")?.precomposed() }
    named["icon.poll.multiple"] = { NSImage(named: "Icon_Poll_multiple")?.precomposed() }
    named["icon.poll.plus"] = { NSImage(named: "Icon_Poll_plus")?.precomposed() }
    named["icon.poll.rotate"] = { NSImage(named: "Icon_Poll_rotate")?.precomposed() }
    named["icon.poll.shuffle"] = { NSImage(named: "Icon_Poll_shuffle")?.precomposed() }
    named["icon.poll.checkbox"] = { NSImage(named: "Icon_Poll_checkbox")?.precomposed() }
    named["icon.poll.stopwatch"] = { NSImage(named: "Icon_Poll_stopwatch")?.precomposed() }
    named["icon.poll.subscribers"] = { NSImage(named: "Icon_Poll_Subscribers")?.precomposed() }
    named["icon.poll.country"] = { NSImage(named: "Icon_Poll_Country")?.precomposed() }
    named["icon.audioSearch"] = { TelegramThemeHooks.shared.image(.iconTouchBarSearch).precomposed(colors.accentIcon) }
    named["icon.audioPlaceholder"] = { icons.playerMusicPlaceholder }
    named["icon.playlist.scrubber"] = {
        generateImage(NSMakeSize(8, 8), contextGenerator: { size, context in
            let rect = CGRect(origin: .zero, size: size)
            context.clear(rect)
            context.setFillColor(colors.accent.cgColor)
            context.fillEllipse(in: rect)
        })
    }
    named["icon.playlist.previous"] = { icons.playlist_prev }
    named["icon.playlist.previousLocked"] = { icons.playlist_prev_locked }
    named["icon.playlist.next"] = { icons.playlist_next }
    named["icon.playlist.nextLocked"] = { icons.playlist_next_locked }
    named["icon.playlist.order.normal"] = { icons.playlist_order_normal }
    named["icon.playlist.order.reversed"] = { icons.playlist_order_reversed }
    named["icon.playlist.order.random"] = { icons.playlist_order_random }
    named["icon.playlist.repeat.none"] = { icons.playlist_repeat_none }
    named["icon.playlist.repeat.one"] = { icons.playlist_repeat_one }
    named["icon.playlist.repeat.circle"] = { icons.playlist_repeat_circle }
    named["icon.audioPlay"] = { icons.chatMusicPlay }
    named["icon.searchField"] = { TelegramThemeHooks.shared.image(.iconSearchField).precomposed(colors.grayIcon) }
    named["icon.gifPanelRecent"] = { colors.isDark ? icons.gif_recent : icons.gif_recent._NSImage.precomposed(colors.text) }
    named["icon.gifPanelRecentActive"] = { colors.isDark ? icons.gif_recent_active : icons.gif_recent_active._NSImage.precomposed(colors.text) }
    named["icon.gifPanelTrending"] = { colors.isDark ? icons.gif_trending : icons.gif_trending._NSImage.precomposed(colors.text) }
    named["icon.gifPanelTrendingActive"] = { colors.isDark ? icons.gif_trending_active : icons.gif_trending_active._NSImage.precomposed(colors.text) }
    named["icon.stickerPanelFavorite"] = { colors.isDark ? icons.stickers_favorite : icons.stickers_favorite._NSImage.precomposed(colors.text) }
    named["icon.stickerPanelFavoriteActive"] = { colors.isDark ? icons.stickers_favorite_active : icons.stickers_favorite_active._NSImage.precomposed(colors.text) }
    named["icon.stickerPanelRecent"] = { colors.isDark ? icons.emojiRecentTab : icons.emojiRecentTab._NSImage.precomposed(colors.text) }
    named["icon.stickerPanelRecentActive"] = { colors.isDark ? icons.emojiRecentTabActive : icons.emojiRecentTabActive._NSImage.precomposed(colors.text) }
    named["icon.stickerPanelFeatured"] = { colors.isDark ? icons.stickers_add_featured : icons.stickers_add_featured._NSImage.precomposed(colors.text) }
    named["icon.stickerPanelFeaturedUnread"] = { colors.isDark ? icons.stickers_add_featured_unread : icons.stickers_add_featured_unread._NSImage.precomposed(colors.text) }
    named["icon.stickerPanelClear"] = { icons.wallpaper_color_close }
    named["icon.wallpaperColorAdd"] = { icons.wallpaper_color_add }
    named["icon.searchClear"] = { TelegramThemeHooks.shared.image(.iconSearchClear).precomposed(colors.grayIcon) }
    named["icon.globalPostSearch"] = { NSImage(named: "Icon_GlobalSearch")?.precomposed(colors.underSelectedColor) }
    named["icon.globalPostSearchChevron"] = { NSImage(named: "Icon_GlobalSearch_Chevron")?.precomposed(colors.underSelectedColor) }
    named["icon.shareModalClose"] = { icons.modalClose }
    named["icon.chatNavigationBack"] = { icons.chatNavigationBack }
    named["icon.modalShare"] = { icons.modalShare }
    named["icon.chatSendMessage"] = { icons.chatSendMessage }
    named["icon.groupBlockBoost"] = { TelegramThemeHooks.shared.image(.iconGroupBlockBoost).precomposed(colors.accent) }
    let images = LoomThemeImages { name in
        let boostPrefix = "icon.fragmentBoostLevel."
        if name.hasPrefix(boostPrefix), let level = Int(name.dropFirst(boostPrefix.count)) {
            return generateDisclosureActionBoostLevelBadgeImage(text: L.boost.badgeLevel(level))
        }
        return named[name]?() ?? loomSymbolImage(name, colors: colors)
    }
    for count in [1, 2, 3, 4, 5, 10] {
        named["icon.giftCount\(count)x"] = { generateTextIcon(.initialize(string: "\(count)x", color: colors.accent, font: .medium(.title))) }
    }
    var loomTheme = LoomTheme.telegram(colors, nextIcon: next, images: images.image)
    loomTheme.nativeFonts["chatListSearchTitle"] = presentation.fonts.medium(.title)
    loomTheme.nativeFonts["chatListSearchDate"] = presentation.fonts.normal(.short)
    loomTheme.nativeFonts["chatListMiniApp"] = presentation.fonts.medium(.text)
    loomTheme.nativeFonts["chatListMonoForum"] = presentation.fonts.normal(.small)
    loomTheme.nativeFonts["chatListSearchText"] = presentation.fonts.normal(.text)
    loomTheme.nativeFonts["chatListSearchApprovalTitle"] = presentation.fonts.medium(.header)
    loomTheme.nativeFonts["chatListSearchApprovalQuery"] = presentation.fonts.normal(.header)
    loomTheme.nativeFonts["tokenTitle"] = presentation.fonts.normal(.title)
    loomTheme.nativeFonts["chatListTopicPreview"] = presentation.fonts.normal(.text)
    loomTheme.nativeFonts["chatListTopicMain"] = presentation.fonts.normal(.text)
    loomTheme.setNativeRichTruncationInk(presentation.colors.grayText.cgColor, for: "chatListTopicMain")
    loomTheme.imageScale = System.backingScale
    let filter = presentation.contentFilter
    if !filter.isIdentity {
        loomTheme.hostTextContentFilter = .init(id: filter, applyBGRA: filter.applyBGRA)
    }
    loomTheme.colors["emptyChatBackground"] = presentation.chatBackground.cgColor
    loomTheme.colors["emptyChatService"] = presentation.chatServiceItemColor.cgColor
    loomTheme.colors["emptyChatServiceText"] = presentation.chatServiceItemTextColor.cgColor
    loomTheme.prefetchImages = images.prefetch
    loomTheme.wallpaperProvider = { (loomWallpaperMode(presentation.backgroundMode), AnimatedGradientBackgroundView.sharedPhase) }
    return loomTheme
}

func loomNativeLink(_ value: Any) -> Any {
    if let markdown = value as? LoomMarkdownLink { return inAppLink.callback(markdown.target, { _ in }) }
    guard let target = value as? String else { return value }
    if isValidEmail(target) || URL(string: target)?.scheme?.isEmpty == false {
        return inAppLink.external(link: target, false)
    }
    return inAppLink.callback(target, { _ in })
}

func telegramLoomContext(_ presentation: TelegramPresentationTheme) -> LoomUIContext {
    var context = LoomUIContext(theme: telegramLoomTheme(presentation), localize: _NSLocalizedString)
    #if DEBUG
    context.liveAppearance = LoomLiveRegistry.shared?.liveAppearance
    context.localize = { LoomDebugEditor.checkoutLocalization($0) ?? _NSLocalizedString($0) }
    #endif
    context.theme.colors["themePreviewService"] = presentation.chatServiceItemColor.cgColor
    context.theme.colors["themePreviewServiceSelected"] = presentation.chatServiceItemColor.darker().cgColor
    context.libraries = telegramLoomLibraries
    context.textMenu = { view, menu in view.showTextMenu(menu, nativeLink: loomNativeLink) }
    context.copyText = { LoomView.copyTextToPasteboard($0) }
    context.copyAttributedText = { text in
        let linked = NSMutableAttributedString(attributedString: text)
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let value { linked.addAttribute(.link, value: loomNativeLink(value), range: range) }
        }
        return globalLinkExecutor.copyAttributedString(linked)
    }
    context.nativeControls = [.toggle, .stepSlider, .textField]
    context.makeGlass = { LoomLiquidGlass($0) }
    context.makeGlassGroup = { LoomLiquidGlassGroup(spacing: $0) }
    LoomSegmentsLens.enabled = { System.liquidGlass && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    context.format = { key, args in
        #if DEBUG
        if LoomLiveRegistry.shared != nil,
           let edited = formatLoomCheckoutString(key, args.map { $0.localizedArgument }, localized: LoomDebugEditor.checkoutLocalization) {
            return edited
        }
        #endif
        let text = translate(key: key, args.map { $0.localizedArgument })
        return text == "UndefinedKey" ? nil : text
    }
    context.makeNativeControl = { element, changed in
        switch element.kind {
        case .toggle: return LoomSwitchControl(changed)
        case .stepSlider: return LoomStepSliderControl(changed)
        case .textField: return LoomRichInputControl.isRich(element) ? LoomRichInputControl(element, changed: changed) : LoomInputControl(element, changed: changed)
        default: return nil
        }
    }
    context.measureNativeControl = { element, width in
        element.kind == .textField ? (LoomRichInputControl.isRich(element) ? LoomRichInputControl.measure(element, maxWidth: width) : LoomInputControl.measure(element, maxWidth: width)) : nil
    }
    telegramLoomRetheme(&context, presentation)
    return context
}

func installLoomSandboxNatives() {
    LoomSandboxNatives.installed = LoomSandboxNatives(controls: [.toggle, .stepSlider], makeControl: { element, changed in
        switch element.kind {
        case .toggle: return LoomSwitchControl(changed)
        case .stepSlider: return LoomStepSliderControl(changed)
        default: return nil
        }
    }, makeGlass: { LoomLiquidGlass($0) }, makeGlassGroup: { LoomLiquidGlassGroup(spacing: $0) })
}

func loomWallpaperMode(_ mode: TableBackgroundMode) -> LoomWallpaperMode? {
    switch mode {
    case let .color(color):
        return .color(color.cgColor)
    case let .gradient(colors, rotation):
        return .gradient(colors.map { $0.cgColor }, rotation: CGFloat(rotation ?? 0))
    case let .background(image, intensity, colors, rotation, _):
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return .pattern(cg, size: image.size, colors: (colors ?? []).map { $0.cgColor }, intensity: CGFloat(intensity ?? 50), rotation: CGFloat(rotation ?? 0))
    case .plain, .tiled:
        return nil
    }
}

func loomRowsFlipped(_ image: CGImage) -> CGImage? {
    guard let data = image.dataProvider?.data as Data?, let space = image.colorSpace else { return nil }
    let row = image.bytesPerRow
    var flipped = Data(count: data.count)
    flipped.withUnsafeMutableBytes { out in
        data.withUnsafeBytes { input in
            for y in 0..<image.height {
                let from = (image.height - 1 - y) * row
                out.baseAddress!.advanced(by: y * row).copyMemory(from: input.baseAddress!.advanced(by: from), byteCount: row)
            }
        }
    }
    guard let provider = CGDataProvider(data: flipped as CFData) else { return nil }
    return CGImage(width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent, bitsPerPixel: image.bitsPerPixel, bytesPerRow: row, space: space, bitmapInfo: image.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent)
}

func loomNamedImages(check: CGImage?, icons: TelegramIconsTheme, upright: @escaping (CGImage) -> CGImage?) -> [String: () -> CGImage?] {
    return [
        "check": { check },
        "icon.premiumLockGray": { icons.premium_lock_gray },
        "icon.premiumLock": { icons.premium_lock },
        "icon.contactSetPhoto": { upright(icons.contact_set_photo) },
        "icon.settingsQrCode": { icons.wallet_qr },
        "icon.messagePriceStar": { TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(zoom: 0.75) },
        "icon.starCurrency": { TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed() },
        "icon.generalSelect": { icons.generalSelect },
        "icon.widgetPeers.favorite": { icons.widget_peers_favorite },
        "icon.widgetPeers.favorite.active": { icons.widget_peers_favorite_active },
        "icon.widgetPeers.recent": { icons.widget_peers_recent },
        "icon.widgetPeers.recent.active": { icons.widget_peers_recent_active },
        "icon.widgetPeers.both": { icons.widget_peers_both },
        "icon.widgetPeers.both.active": { icons.widget_peers_both_active },
        "icon.fastCopyLink": { icons.fast_copy_link },
        "icon.channelIntro": { icons.channelIntro },
        "icon.boostLightning": { NSImage(resource: .iconBoostLighting).precomposed() },
        "icon.boostPerk.story": { icons.channel_feature_stories },
        "icon.boostPerk.reaction": { icons.channel_feature_reaction },
        "icon.boostPerk.nameColor": { icons.channel_feature_name_color },
        "icon.boostPerk.profileColor": { icons.channel_feature_cover_color },
        "icon.boostPerk.profileIcon": { icons.channel_feature_cover_icon },
        "icon.boostPerk.linkColor": { icons.channel_feature_link_color },
        "icon.boostPerk.linkIcon": { icons.channel_feature_link_icon },
        "icon.boostPerk.emojiStatus": { icons.channel_feature_status },
        "icon.boostPerk.wallpaper": { icons.channel_feature_background },
        "icon.boostPerk.customWallpaper": { icons.channel_feature_background_photo },
        "icon.boostPerk.audioTranscription": { icons.channel_feature_voice_to_text },
        "icon.boostPerk.emojiPack": { icons.channel_feature_emoji_pack },
        "icon.boostPerk.noAds": { icons.channel_feature_no_ads },
        "icon.boostPerk.autoTranslation": { icons.channel_feature_autotranslate },
        "icon.scam": { icons.scam },
        "icon.fake": { icons.fake },
        "icon.verifyDialog": { icons.verifyDialog },
        "icon.chatAttachLocation": { icons.chatAttachLocation },
        "icon.locationPin": { icons.locationPin },
        "icon.locationMapLocated": { icons.locationMapLocated },
        "icon.locationMapPin": { icons.locationMapPin },
        "icon.locationMapLocate": { icons.locationMapLocate },
        "icon.settingsNotifications": { upright(icons.settingsNotifications) },
        "icon.create_new_message_general": { upright(icons.create_new_message_general) },
        "icon.chat_filter_add": { upright(icons.chat_filter_add) },
        "icon.notificationSoundAdd": { upright(icons.notification_sound_add) },
        "icon.settingsPrivacy": { upright(icons.settingsSecurity) },
        "icon.settingsStorage": { upright(icons.settingsStorage) },
        "icon.settingsLanguage": { upright(icons.settingsLanguage) },
        "icon.settingsAppearance": { upright(icons.settingsAppearance) },
        "icon.settingsStickers": { upright(icons.settingsStickers) },
        "icon.settingsProfile": { upright(icons.settingsProfile) },
        "icon.settingsProxy": { upright(icons.settingsProxy) },
        "icon.settingsAskQuestion": { upright(icons.settingsAskQuestion) },
        "icon.settingsFaq": { upright(icons.settingsFaq) },
        "icon.logoutOptionAddAccount": { upright(icons.logoutOptionAddAccount) },
        "icon.logoutOptionSetPasscode": { upright(icons.logoutOptionSetPasscode) },
        "icon.logoutOptionClearCache": { upright(icons.logoutOptionClearCache) },
        "icon.logoutOptionChangePhoneNumber": { upright(icons.logoutOptionChangePhoneNumber) },
        "icon.logoutOptionContactSupport": { upright(icons.logoutOptionContactSupport) },
        "icon.emptySearch": { icons.emptySearch },
        "icon.groupStickerNotFound": { icons.groupStickerNotFound },
        "icon.stickerPackDelete": { icons.stickerPackDelete },
        "icon.chatSearch": { icons.chatSearch },
        "icon.emojiSmileTab": { icons.emojiSmileTab },
        "icon.chatActions": { icons.chatActions },
        "icon.chatActionInfo": { icons.chatActionInfo },
        "icon.chatActionsActive": { icons.chatActionsActive },
        "icon.composeNewChat": { icons.composeNewChat },
        "icon.chatListContactsAdd": { icons.contactsNewContact },
        "icon.chatListBack": { icons.chatNavigationBack },
        "icon.chatListProxyOff": { icons.proxyEnable },
        "icon.chatListProxyOnline": { icons.proxyEnabled },
        "icon.chatListProxyConnecting": { icons.proxyState },
        "icon.instantViewActions": { icons.instantViewActions },
        "icon.instantViewActionsActive": { icons.instantViewActionsActive },
        "icon.instantViewBack": { icons.instantViewBack },
        "icon.instantViewSafari": { icons.instantViewSafari },
        "icon.instantViewShare": { icons.instantViewShare },
        "icon.channelStatsLikes": { icons.channel_stats_likes },
        "icon.channelStatsShares": { icons.channel_stats_shares },
        "icon.storageMusicPlay": { icons.storage_music_play },
        "icon.storageMusicPause": { icons.storage_music_pause },
        "icon.storageMediaPlay": { icons.storage_media_play },
        "icon.chatToggleSelected": { icons.chatToggleSelected },
        "icon.chatToggleUnselected": { icons.chatToggleUnselected },
        "icon.peerMediaDownloadFileStart": { icons.peerMediaDownloadFileStart },
        "icon.peerMediaDownloadFilePause": { icons.peerMediaDownloadFilePause },
        "icon.deleteItem": { icons.deleteItem },
        "icon.chatListPinned": { upright(icons.pinnedImage) },
        "icon.chatListMuted": { upright(icons.dialogMuteImage) },
        "icon.newChatCamera": { icons.newChatCamera },
        "icon.deleteItemDisabled": { icons.deleteItemDisabled },
        "icon.resort": { icons.resort },
        "icon.stickersAddFeatured": { upright(icons.stickersAddFeatured) },
        "icon.stickersAddedFeatured": { upright(icons.stickersAddedFeatured) },
        "icon.installedStickersSuggest": { upright(icons.installed_stickers_suggest) },
        "icon.installedStickersLoop": { upright(icons.installed_stickers_loop) },
        "icon.installedStickersTrending": { upright(icons.installed_stickers_trending) },
        "icon.installedStickersArchive": { upright(icons.installed_stickers_archive) },
        "icon.installedStickersCustomEmoji": { upright(icons.installed_stickers_custom_emoji) },
        "icon.installedStickersReactions": { upright(icons.installed_stickers_reactions) },
        "icon.installedStickersDynamicOrder": { upright(icons.installed_stickers_dynamic_order) },
        "icon.dataStorageUsage": { upright(TelegramThemeHooks.shared.image(.iconStorageUsage).precomposed(flipVertical: true)) },
        "icon.dataNetworkUsage": { upright(TelegramThemeHooks.shared.image(.iconNetworkUsage).precomposed(flipVertical: true)) },
        "icon.recentDismiss": { icons.recentDismiss },
        "icon.statisticsShares": { upright(icons.channel_stats_shares) },
        "icon.statisticsReactions": { icons.channel_stats_likes },
        "icon.clearChatHistory": { upright(icons.destruct_clear_history) },
        "icon.chatGroupToggleSelected": { icons.chatGroupToggleSelected },
        "icon.chatGroupToggleUnselected": { icons.chatGroupToggleUnselected },
        "icon.generalCheck": { icons.generalCheck },
        "icon.proxyAddProxy": { upright(icons.proxyAddProxy) },
        "icon.generalDelete": { upright(icons.general_delete) },
        "icon.peerInfoAddMember": { upright(icons.peerInfoAddMember) },
        "icon.chatAdmins": { TelegramThemeHooks.shared.image(.iconChatAdmins).precomposed() },
        "icon.profile_removed": { upright(icons.profile_removed) },
        "icon.profileEditPhoto": { icons.profile_edit_photo },
        "icon.communityAvatarStack": { NSImage(named: "Icon_Community_AvatarStack")?.precomposed() },
        "icon.chatSearchUp": { upright(icons.chatSearchUp) },
        "icon.chatSearchUpDisabled": { upright(icons.chatSearchUpDisabled) },
        "icon.chatSearchDown": { upright(icons.chatSearchDown) },
        "icon.chatFilterAdd": { upright(icons.chat_filter_add) },
        "icon.proxyConnectedListItem": { icons.proxyConnectedListItem },
        "icon.proxyNextWaitingListItem": { icons.proxyNextWaitingListItem },
        "icon.proxyInfoListItem": { icons.proxyInfoListItem },
        "icon.proxyDeleteListItem": { icons.proxyDeleteListItem },
        "icon.liteMode.video": { TelegramThemeHooks.shared.image(.iconLiteModeVideos).precomposed() },
        "icon.liteMode.gif": { TelegramThemeHooks.shared.image(.iconLiteModeGifs).precomposed() },
        "icon.liteMode.stickers": { TelegramThemeHooks.shared.image(.iconLiteModeStickers).precomposed() },
        "icon.liteMode.emoji": { TelegramThemeHooks.shared.image(.iconLiteModeEmoji).precomposed() },
        "icon.liteMode.emoji_effects": { TelegramThemeHooks.shared.image(.iconLiteModeEmojiEffects).precomposed() },
        "icon.liteMode.animations": { TelegramThemeHooks.shared.image(.iconLiteModeEffects).precomposed() },
        "icon.liteMode.blur": { TelegramThemeHooks.shared.image(.iconLiteModeBlur).precomposed() },
        "icon.liteMode.menu_animations": { TelegramThemeHooks.shared.image(.iconLiteModeMenu).precomposed() },
        "icon.pollAddOption": { icons.pollAddOption },
        "icon.pollSelected": { icons.poll_selected },
        "icon.pollQuizUnselected": { icons.poll_quiz_unselected },
        "icon.sendMessageLarge": { icons.send_message_large },
        "icon.chatEntertainment": { icons.chatEntertainment },
        "icon.chatInlineDismiss": { icons.chatInlineDismiss },
        "icon.chatInputStar": { icons.chat_input_star },
        "icon.passportInfo": { TelegramThemeHooks.shared.image(.iconSettingsBio).precomposed(theme.colors.text) },
        "icon.passportSettings": { icons.passportSettings },
        "icon.twoStepVerificationCreateIntro": { icons.twoStepVerificationCreateIntro },
        "icon.secureIdAuth": { icons.secureIdAuth },
        "icon.passportPassport": { upright(icons.passportPassport) },
        "icon.passportIdCard": { upright(icons.passportIdCard) },
        "icon.passportIdCardReverse": { upright(icons.passportIdCardReverse) },
        "icon.passportDriverLicense": { upright(icons.passportDriverLicense) },
        "icon.passportSelfie": { upright(icons.passportSelfie) },
    ]
}

private final class LoomSwitchControl: LoomNativeControl {
    private let switchView = SwitchView()
    private var controlled = false
    var view: NSView { switchView }

    init(_ changed: @escaping (Value) -> Void) {
        switchView.stateChanged = { [weak self, weak switchView] in
            guard let self, let switchView else { return }
            changed(.bool(self.controlled ? !switchView.isOn : switchView.isOn))
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let style = element.style
        if style.controlled != controlled {
            controlled = style.controlled
            switchView.autoswitch = !controlled
        }
        if style.offTint != nil || style.disabledTint != nil {
            let colors = presentation.colors
            func color(_ ref: ColorRef?, _ token: String, _ fallback: NSColor) -> NSColor {
                ref == nil ? fallback : NSColor(cgColor: theme.color(ref, default: token)) ?? fallback
            }
            let appearance = SwitchViewAppearance(backgroundColor: colors.background, stateOnColor: color(style.tint, "accent", colors.accent), stateOffColor: color(style.offTint, "track", colors.grayForeground), disabledColor: color(style.disabledTint, "disabledTrack", colors.grayTransparent), borderColor: colors.border)
            if switchView.presentation != appearance { switchView.presentation = appearance }
        }
        let on = style.value != 0
        if switchView.isOn != on { switchView.setIsOn(on, animated: animated) }
        let enabled = !element.style.disabled
        switchView.userInteractionEnabled = enabled
        switchView.isEnabled = enabled
    }
}

private final class LoomLiquidGlass: LoomHostedGlass {
    let glass: LiquidGlassView
    private weak var appliedTheme: PresentationTheme?
    private var glassSettingObserver: NSObjectProtocol?
    var view: NSView { glass }

    init(_ spec: LoomGlassSpec) {
        let force: LiquidGlassAppearance? = spec.appearance == "dark" ? .forceDark : spec.appearance == "light" ? .forceLight : nil
        glass = LiquidGlassView(frame: .zero, cornerRadius: spec.radius, hasShadow: spec.shadow, hasBorder: spec.border, tintAlpha: spec.tintAlpha, forceAppearance: force, customTint: spec.tint.flatMap { NSColor(cgColor: $0) }, forceBlur: spec.forceBlur)
        if !spec.forceBlur {
            glassSettingObserver = NotificationCenter.default.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.rebuildForGlassSetting()
                }
            }
        }
    }

    deinit {
        if let glassSettingObserver {
            NotificationCenter.default.removeObserver(glassSettingObserver)
        }
    }

    private func rebuildForGlassSetting() {
        let applied = appliedTheme ?? presentation
        appliedTheme = applied
        glass.updateLocalizationAndTheme(theme: applied)
    }

    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {
        update(spec, size: size, transition: transition, layout: .standalone)
    }

    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?, layout: LoomHostedGlassLayout) {
        glass.cornerRadius = spec.radius
        glass.hasShadow = spec.shadow
        glass.hasBorder = spec.border
        glass.tintAlpha = spec.tintAlpha
        glass.customTint = spec.tint.flatMap { NSColor(cgColor: $0) }
        if appliedTheme !== presentation {
            appliedTheme = presentation
            glass.updateLocalizationAndTheme(theme: presentation)
        }
        guard layout != .deferred else { return }
        if layout == .grouped {
            glass.updateLayout(size: size, transition: .immediate)
            return
        }
        let frame = CGRect(origin: .zero, size: size)
        guard let transition, glass.frame != frame else {
            glass.frame = frame
            glass.updateLayout(size: size, transition: .immediate)
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = transition.duration
            ctx.timingFunction = transition.timingFunction
            ctx.allowsImplicitAnimation = true
            glass.frame = frame
            glass.updateLayout(size: size, transition: .immediate)
        }
    }
}

private final class LoomLiquidGlassGroup: LoomHostedGlassGroup {
    private let container: GlassContainerView
    private var placed: [ObjectIdentifier: CGRect] = [:]
    var view: NSView { container }

    init(spacing: CGFloat) {
        container = GlassContainerView(frame: .zero, flipped: true, spacing: spacing)
    }

    func add(_ glass: LoomHostedGlass) {
        guard let member = glass as? LoomLiquidGlass else { return }
        placed[ObjectIdentifier(member.glass)] = nil
        container.addGhost(member.glass)
    }

    func remove(_ glass: LoomHostedGlass) {
        guard let member = glass as? LoomLiquidGlass else { return }
        container.removeGhost(member.glass)
        placed[ObjectIdentifier(member.glass)] = nil
        let effect: NSView = member.glass.effectView
        if effect.superview !== member.glass { member.glass.addSubview(effect, positioned: .below, relativeTo: nil) }
        effect.frame = member.glass.bounds
    }

    func setOrder(_ glasses: [LoomHostedGlass]) -> Bool {
        guard let members = glasses as? [LoomLiquidGlass] else { return false }
        return container.setGhostOrder(members.map(\.glass))
    }

    func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer] {
        guard let member = glass as? LoomLiquidGlass else { return [] }
        let key = ObjectIdentifier(member.glass)
        if placed[key] != frame || transition == nil {
            placed[key] = frame
            container.setGhostFrame(member.glass, frame: frame, duration: transition?.duration ?? 0, timingFunction: transition?.timingFunction)
        }
        let effect: NSView = member.glass.effectView
        return [(effect.superview === member.glass ? member.glass : effect).layer].compactMap { $0 }
    }

    func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?) {
        guard let member = glass as? LoomLiquidGlass else { return }
        container.setGhostTransform(member.glass, transform: transform, spring: spring.map {
            GlassTouchEffect.SpringParameters(mass: $0.mass, stiffness: $0.stiffness, damping: $0.damping, initialVelocity: 0)
        })
    }

    func layout(size: CGSize) {
        container.updateLayout(size: size, transition: .immediate)
    }
}

private final class LoomStepSliderControl: LoomNativeControl {
    private let control = SelectSizeControl(frame: .zero)
    var view: NSView { control }

    init(_ changed: @escaping (Value) -> Void) {
        control.exposesAccessibility = true
        control.onSelect = { index in
            changed(.int(index))
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let style = element.style
        var titles: [String] = []
        var images: [CGImage?] = []
        var values: [String] = []
        var titled = false
        for step in style.steps.asList ?? [] {
            if case let .record(fields) = step {
                if fields["title"] != nil {
                    titled = true
                }
                let title = fields["title"]?.text ?? ""
                titles.append(title)
                images.append(fields["image"].flatMap { theme.images?($0.text) })
                values.append(fields["label"]?.text ?? title)
            } else {
                titled = true
                titles.append(step.text)
                images.append(nil)
                values.append(step.text)
            }
        }
        var markers: (min: CGFloat, max: CGFloat)?
        if let list = style.markers.asList, list.count == 2, let low = list[0].asDouble, let high = list[1].asDouble {
            markers = (CGFloat(low), CGFloat(high))
        }
        func color(_ token: String) -> NSColor {
            NSColor(cgColor: theme.color(nil, default: token)) ?? .clear
        }
        let appearance = NSAppearance.loom(dark: theme.isDark) ?? NSAppearance.current!
        let colors = SelectSizeControl.Colors(accent: color("accent"), grayText: color("secondary"), text: color("text"), background: color("card"), border: color("separator"), appearance: appearance)
        let padding = style.padding
        let insets = NSEdgeInsets(top: padding.top, left: padding.leading, bottom: padding.bottom, right: padding.trailing)
        let model = SelectSizeControl.Model(count: titles.count, titles: titled ? titles : nil, titlesImages: images.contains { $0 != nil } ? images : nil, markers: markers, mode: .modern(insets), colors: colors)
        control.accessibilityValues = values
        control.setAccessibilityLabel(style.accessibilityLabel.isEmpty ? [values.first, values.last].compactMap { $0 }.joined(separator: " \u{2013} ") : style.accessibilityLabel)
        control.update(model, current: Int(style.value.rounded()))
    }
}

func makeLoomMediaControl(_ source: String, context: AccountContext) -> LoomNativeControl? {
    LoomMediaControl.make(source, context: context)
}

private final class LoomMediaControl: LoomNativeControl {
    let view: NSView
    private var opacityKeyframes: LoomKeyframes?

    private init(_ view: NSView) {
        self.view = view
    }

    static func menu(_ source: String) -> LoomMediaControl? {
        let parts = source.split(separator: ":")
        guard parts.count > 2, parts[0] == "lottie", parts[2] == "menu", let sticker = LocalAnimatedSticker(rawValue: String(parts[1])) else { return nil }
        return LoomMediaControl(LoomMenuLottieMedia(sticker))
    }

    static func make(_ source: String, context: AccountContext) -> LoomMediaControl? {
        guard let colon = source.firstIndex(of: ":") else { return nil }
        let kind = source[..<colon]
        let value = String(source[source.index(after: colon)...])
        switch kind {
        case "lottie":
            let parts = value.split(separator: ":")
            guard let name = parts.first, let sticker = LocalAnimatedSticker(rawValue: String(name)) else { return nil }
            if parts.dropFirst().contains("once") {
                return LoomMediaControl(LoomOnceLottieMedia(sticker, context: context))
            }
            if parts.dropFirst().contains("still") {
                return LoomMediaControl(LoomStillLottieMedia(sticker, tinted: parts.dropFirst().contains("tint"), context: context))
            }
            var recolor: (color: NSColor, keyPaths: [String])?
            if let index = parts.firstIndex(of: "recolor"), index + 1 < parts.count, let rgb = UInt32(parts[index + 1]) {
                recolor = (NSColor(rgb: rgb), parts[(index + 2)...].map(String.init))
            }
            return LoomMediaControl(LoomLottieMedia(sticker, tinted: parts.dropFirst().contains("tint"), loops: parts.dropFirst().contains("loop"), recolor: recolor, context: context))
        case "emoji":
            guard let fileId = Int64(value) else { return nil }
            return LoomMediaControl(LoomEmojiMedia(fileId, context: context))
        case "starsEffect":
            return LoomMediaControl(LoomStarsEffectMedia(frame: .zero))
        case "sticker":
            guard let source = LoomStickerSource(source) else { return nil }
            if source.inline {
                return LoomMediaControl(LoomInlineStickerMedia(source, context: context))
            }
            return LoomMediaControl(LoomStickerFileMedia(source, context: context))
        case "peerStatus":
            let parts = value.split(separator: ":")
            guard let raw = parts.first.flatMap({ Int64($0) }) else { return nil }
            return LoomMediaControl(LoomPeerStatusMedia(PeerId(raw), left: parts.contains("left"), selected: parts.contains("selected"), context: context))
        default:
            return nil
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let tint = element.style.foreground.flatMap { NSColor(cgColor: theme.color($0, default: "text")) }
        if let menu = view as? LoomMenuLottieMedia {
            menu.update(tint: tint, hot: element.style.image.hasSuffix(":hot"))
        }
        if let sticker = view as? LoomStickerMedia, let source = LoomStickerSource(element.style.image) {
            sticker.set(source)
        }
        (view as? LoomMediaContent)?.update(size: element.frame.size, tint: tint)
        updateOpacityKeyframes(element.style.keyframes)
        if view.alphaValue != element.style.opacity {
            view.alphaValue = element.style.opacity
        }
    }

    private func updateOpacityKeyframes(_ keyframes: LoomKeyframes?) {
        let frames = keyframes.flatMap { ($0.values["opacity"]?.count ?? 0) > 1 ? $0 : nil }
        guard frames != opacityKeyframes else { return }
        opacityKeyframes = frames
        let key = "loom.media.opacity"
        if frames != nil, view.layer == nil { view.wantsLayer = true }
        guard let layer = view.layer else { return }
        layer.removeAnimation(forKey: key)
        guard let frames, let values = frames.values["opacity"] else { return }
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = values.map { NSNumber(value: $0) }
        if let times = frames.times, times.count == values.count {
            animation.keyTimes = times.map { NSNumber(value: $0) }
        }
        let timing: CAMediaTimingFunction
        switch frames.timing {
        case let .named(name):
            switch name {
            case "linear": timing = CAMediaTimingFunction(name: .linear)
            case "easeIn": timing = CAMediaTimingFunction(name: .easeIn)
            case "easeOut": timing = CAMediaTimingFunction(name: .easeOut)
            case "easeInOut": timing = CAMediaTimingFunction(name: .easeInEaseOut)
            default: timing = CAMediaTimingFunction(name: .default)
            }
        case let .bezier(a, b, c, d):
            timing = CAMediaTimingFunction(controlPoints: Float(a), Float(b), Float(c), Float(d))
        }
        animation.timingFunctions = Array(repeating: timing, count: values.count - 1)
        animation.duration = frames.duration
        animation.repeatCount = frames.repeatCount
        animation.autoreverses = frames.autoreverse
        animation.isRemovedOnCompletion = frames.repeatCount != .infinity
        if frames.delay > 0 {
            animation.beginTime = CACurrentMediaTime() + frames.delay
            animation.fillMode = .backwards
        }
        layer.add(animation, forKey: key)
    }
}

private final class LoomMenuLottieMedia: NSView {
    private let sticker: LocalAnimatedSticker
    private var drawable: AppMenuAnimatedImage?
    private var tint: NSColor?
    private var hot = false

    init(_ sticker: LocalAnimatedSticker) {
        self.sticker = sticker
        super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(tint: NSColor?, hot: Bool) {
        let color = tint ?? theme.colors.text
        if let drawable {
            if color != self.tint { drawable.setColor(color) }
        } else {
            let drawable = AppMenuAnimatedImage(sticker, color, ContextMenuItem(""))
            addSubview(drawable)
            self.drawable = drawable
        }
        self.tint = color
        if hot, !self.hot { drawable?.updateState(.Hover) }
        self.hot = hot
    }
}

private class LoomMediaContent: View {
    private let observer = AnimatableContentTokenObserver()
    private(set) var size: NSSize = .zero
    private(set) var tint: NSColor?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(size: NSSize, tint: NSColor?) {
        guard size != self.size || tint != self.tint, size.width > 0, size.height > 0 else { return }
        self.size = size
        self.tint = tint
        load(size)
    }

    func load(_ size: NSSize) {
    }

    func playbackChanged() {
    }

    var playable: Bool {
        guard let window, !NSIsEmptyRect(visibleRect) else { return false }
        return window.isKeyWindow || !window.canBecomeKey
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observer.update(for: self) { [weak self] _ in self?.playbackChanged() }
        playbackChanged()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        let moved = newOrigin != frame.origin
        super.setFrameOrigin(newOrigin)
        if moved { playbackChanged() }
    }

    deinit {
        observer.removeObservers()
    }
}

private final class LoomLottieMedia: LoomMediaContent {
    private var sticker: LocalAnimatedSticker?
    private var tinted = false
    private var loops = false
    private var recolor: (color: NSColor, keyPaths: [String])?
    private weak var context: AccountContext?
    private var player: MediaAnimatedStickerView?

    convenience init(_ sticker: LocalAnimatedSticker, tinted: Bool, loops: Bool, recolor: (color: NSColor, keyPaths: [String])?, context: AccountContext) {
        self.init(frame: .zero)
        self.sticker = sticker
        self.tinted = tinted
        self.loops = loops
        self.recolor = recolor
        self.context = context
    }

    override func load(_ size: NSSize) {
        guard let sticker, let context else { return }
        let current: MediaAnimatedStickerView
        if let player {
            current = player
            current.frame = size.bounds
        } else {
            current = MediaAnimatedStickerView(frame: size.bounds)
            player = current
            addSubview(current)
        }
        var parameters = sticker.parameters
        if loops {
            parameters = ChatAnimatedStickerMediaLayoutParameters(playPolicy: .loop, alwaysAccept: true, hidePlayer: false, media: sticker.file, noThumb: true)
        }
        if tinted, let tint {
            parameters.colors = [.init(keyPath: "", color: tint)]
        } else if let recolor, !recolor.keyPaths.isEmpty {
            parameters.colors = recolor.keyPaths.map { .init(keyPath: $0, color: recolor.color) }
        }
        current.update(with: sticker.file, size: size, context: context, parent: nil, parameters: parameters, animated: false, positionFlags: nil, approximateSynchronousValue: false)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func playbackChanged() {
        player?.updatePlayerIfNeeded()
    }
}

private final class LoomOnceLottieMedia: LoomMediaContent {
    private var sticker: LocalAnimatedSticker?
    private weak var context: AccountContext?
    private var player: InlineStickerItemLayer?

    convenience init(_ sticker: LocalAnimatedSticker, context: AccountContext) {
        self.init(frame: .zero)
        self.sticker = sticker
        self.context = context
        wantsLayer = true
    }

    override func load(_ size: NSSize) {
        guard let sticker, let context else { return }
        let colors: [LottieColor] = tint.map { [.init(keyPath: "", color: $0)] } ?? []
        let current = InlineStickerItemLayer(account: context.account, file: sticker.file, size: size, playPolicy: .onceEnd, getColors: { _ in colors })
        current.isPlayable = true
        current.frame = size.bounds
        player?.removeFromSuperlayer()
        layer?.addSublayer(current)
        player = current
    }
}

private final class LoomStillLottieMedia: LoomMediaContent {
    private var sticker: LocalAnimatedSticker?
    private var tinted = false
    private weak var context: AccountContext?
    private var player: InlineStickerView?

    convenience init(_ sticker: LocalAnimatedSticker, tinted: Bool, context: AccountContext) {
        self.init(frame: .zero)
        self.sticker = sticker
        self.tinted = tinted
        self.context = context
    }

    override func load(_ size: NSSize) {
        guard let sticker, let context else { return }
        player?.removeFromSuperview()
        let view: InlineStickerView
        if tinted {
            let colors: [LottieColor] = tint.map { [.init(keyPath: "", color: $0)] } ?? []
            view = InlineStickerView(account: context.account, file: sticker.file, size: size, getColors: { _ in colors }, playPolicy: .framesCount(1), controlContent: false, synchronyous: true)
        } else {
            view = InlineStickerView(account: context.account, file: sticker.file, size: size, playPolicy: .framesCount(1))
        }
        player = view
        addSubview(view)
    }
}

private final class LoomEmojiMedia: LoomMediaContent {
    private var fileId: Int64 = 0
    private weak var context: AccountContext?
    private var sticker: InlineStickerView?

    convenience init(_ fileId: Int64, context: AccountContext) {
        self.init(frame: .zero)
        self.fileId = fileId
        self.context = context
    }

    override func load(_ size: NSSize) {
        guard let context else { return }
        sticker?.removeFromSuperview()
        let view = InlineStickerView(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, controlContent: false)
        sticker = view
        addSubview(view)
        playbackChanged()
    }

    override func playbackChanged() {
        sticker?.animateLayer.isPlayable = playable
    }
}

private final class LoomStarsEffectMedia: LoomMediaContent {
    private let effect = StarsButtonEffectLayer()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        wantsLayer = true
        effect.isPlaying = false
        layer?.addSublayer(effect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func load(_ size: NSSize) {
        effect.frame = size.bounds
        effect.update(size: size)
        playbackChanged()
    }

    override func playbackChanged() {
        effect.isPlaying = playable
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct LoomStickerSource: Equatable {
    let fileId: Int64
    let inline: Bool
    let tinted: Bool
    let play: Bool?

    init?(_ name: String) {
        guard let fileId = LoomStickerFiles.fileId(name) else { return nil }
        let flags = name.dropFirst(LoomStickerFiles.prefix.count).split(separator: ":").dropFirst()
        self.fileId = fileId
        self.inline = flags.contains("inline")
        self.tinted = flags.contains("tint")
        self.play = flags.contains("play") ? true : flags.contains("still") ? false : nil
    }
}

private protocol LoomStickerMedia: AnyObject {
    func set(_ source: LoomStickerSource)
}

private final class LoomStickerFileMedia: LoomMediaContent, LoomStickerMedia {
    private var source: LoomStickerSource?
    private weak var context: AccountContext?
    private var player: StickerMediaContentView?
    private var shown: (file: TelegramMediaFile, size: NSSize, tint: NSColor?)?
    private let stillWatch = MetaDisposable()
    private var stillFallback: NSTextField?
    private var retriedStills = Set<MediaId>()

    convenience init(_ source: LoomStickerSource, context: AccountContext) {
        self.init(frame: .zero)
        self.source = source
        self.context = context
    }

    deinit {
        stillWatch.dispose()
    }

    func set(_ source: LoomStickerSource) {
        let previous = self.source
        self.source = source
        if previous?.play != source.play { player?.overridePlayValue = source.play }
        if previous?.fileId != source.fileId, size != .zero { load(size) }
    }

    override func load(_ size: NSSize) {
        guard let context, let source, let file = LoomStickerFiles.owner(of: self)?.file(id: source.fileId) else { return }
        let color = source.tinted ? tint : nil
        if let stale = player, shown?.tint != color {
            stale.removeFromSuperview()
            player = nil
            shown = nil
        }
        if let previous = shown?.file, previous.fileId != file.fileId {
            removeStillFallback()
        }
        let current: StickerMediaContentView
        if let player {
            current = player
        } else {
            current = StickerMediaContentView(frame: size.bounds)
            current.userInteractionEnabled = false
            current.overridePlayValue = source.play
            addSubview(current)
            player = current
        }
        current.frame = size.bounds
        if shown?.file.fileId != file.fileId || shown?.size != size {
            var parameters: ChatMediaLayoutParameters?
            if let color {
                parameters = ChatAnimatedStickerMediaLayoutParameters(playPolicy: .loop, alwaysAccept: true, media: file, colors: [.init(keyPath: "", color: color)], noThumb: true)
            }
            current.update(with: file, size: size, context: context, parent: nil, parameters: parameters)
            current.overridePlayValue = source.play
            shown = (file, size, color)
            if stillFallback != nil {
                showStillFallback(file, size: size)
            } else {
                watchStill(file, tinted: color != nil, context: context)
            }
        }
    }

    override func viewDidMoveToWindow() {
        if window != nil, stillFallback != nil, let file = shown?.file, retriedStills.insert(file.fileId).inserted {
            stillWatch.set(nil)
            removeStillFallback()
            player?.removeFromSuperview()
            player = nil
            shown = nil
        }
        if shown == nil, size != .zero { load(size) }
        super.viewDidMoveToWindow()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func playbackChanged() {
        player?.subviews.forEach { ($0 as? MediaAnimatedStickerView)?.updatePlayerIfNeeded() }
    }

    private func watchStill(_ file: TelegramMediaFile, tinted: Bool, context: AccountContext) {
        guard source?.play == false, !tinted, file.isCustomEmoji else {
            stillWatch.set(nil)
            return
        }
        let fileId = file.fileId
        let completed = context.account.postbox.mediaBox.resourceData(file.resource)
            |> filter { $0.complete }
            |> take(1)
            |> delay(2.0, queue: .mainQueue())
            |> deliverOnMainQueue
        stillWatch.set(completed.start(next: { [weak self] data in
            self?.checkStill(fileId, data: data)
        }))
    }

    private func checkStill(_ fileId: MediaId, data: MediaResourceData) {
        guard source?.play == false, let shown, shown.tint == nil, shown.file.fileId == fileId, let player, player.contents == nil else { return }
        traceMissingStill(shown.file, data: data, view: player)
        showStillFallback(shown.file, size: shown.size)
        let poll = Signal<Void, NoError>.single(Void()) |> delay(1.0, queue: .mainQueue()) |> restart |> take(30) |> deliverOnMainQueue
        stillWatch.set(poll.start(next: { [weak self] in
            self?.resolveStillFallback(fileId)
        }))
    }

    private func resolveStillFallback(_ fileId: MediaId) {
        guard let shown, shown.file.fileId == fileId, stillFallback != nil, player?.contents != nil else { return }
        removeStillFallback()
        stillWatch.set(nil)
    }

    private func showStillFallback(_ file: TelegramMediaFile, size: NSSize) {
        guard let text = file.customEmojiText ?? file.stickerText, !text.isEmpty else { return }
        let label: NSTextField
        if let stillFallback {
            label = stillFallback
        } else {
            label = NSTextField(labelWithString: text)
            addSubview(label)
            stillFallback = label
        }
        label.font = .systemFont(ofSize: floor(size.height * 0.875))
        label.stringValue = text
        label.sizeToFit()
        label.frame = NSRect(x: floor((size.width - label.frame.width) / 2), y: floor((size.height - label.frame.height) / 2), width: label.frame.width, height: label.frame.height)
        player?.isHidden = true
    }

    private func removeStillFallback() {
        stillFallback?.removeFromSuperview()
        stillFallback = nil
        player?.isHidden = false
    }

    private func traceMissingStill(_ file: TelegramMediaFile, data: MediaResourceData, view: StickerMediaContentView) {
        #if DEBUG
        let head = MediaBoxContent.read(path: data.storagePath, offset: 0, count: 16).map { $0.map { String(format: "%02x", $0) }.joined() } ?? "unreadable"
        let content = view.subviews.first
        let route: String
        if content is ChatStickerContentView {
            route = "sticker-image-representation"
        } else if content is VideoStickerContentView {
            route = "video-sticker-player"
        } else if file.mimeType == "image/webp" {
            route = "sticker-image-representation"
        } else if file.isVideoSticker || file.fileName == "webm-preview" {
            route = "animated-sticker-representation(video)"
        } else {
            route = "animated-sticker-representation(lottie)"
        }
        let dimensions = file.dimensions.map { "\($0.width)x\($0.height)" } ?? "none"
        let viewName = content.map { String(describing: type(of: $0)) } ?? "none"
        let line = "sticker still missing: resource=\(file.resource.id.stringRepresentation) mime=\(file.mimeType) fileName=\(file.fileName ?? "none") size=\(file.size.map { String($0) } ?? "none") stored=\(data.size) dimensions=\(dimensions) animated=\(file.isAnimatedSticker) video=\(file.isVideoSticker) view=\(viewName) route=\(route) head=\(head) attempt=\(retriedStills.contains(file.fileId) ? 2 : 1)"
        if !NewsTraceMonitor.log(line) {
            NSLog("%@", line)
        }
        #endif
    }
}

private final class LoomInlineStickerMedia: LoomMediaContent, LoomStickerMedia {
    private var source: LoomStickerSource?
    private weak var context: AccountContext?
    private var player: InlineStickerItemLayer?
    private var shown: (file: TelegramMediaFile, size: NSSize)?

    convenience init(_ source: LoomStickerSource, context: AccountContext) {
        self.init(frame: .zero)
        self.source = source
        self.context = context
        wantsLayer = true
    }

    func set(_ source: LoomStickerSource) {
        let previous = self.source
        self.source = source
        if previous?.fileId != source.fileId, size != .zero { load(size) }
        else if previous?.play != source.play { playbackChanged() }
    }

    override func load(_ size: NSSize) {
        guard let context, let source, let file = LoomStickerFiles.owner(of: self)?.file(id: source.fileId) else { return }
        guard shown?.file.fileId != file.fileId || shown?.size != size else { return }
        let current = InlineStickerItemLayer(account: context.account, file: file, size: size)
        current.superview = self
        current.frame = size.bounds
        player?.removeFromSuperlayer()
        layer?.addSublayer(current)
        player = current
        shown = (file, size)
        playbackChanged()
    }

    override func viewDidMoveToWindow() {
        if shown == nil, size != .zero { load(size) }
        super.viewDidMoveToWindow()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func playbackChanged() {
        player?.isPlayable = source?.play ?? playable
    }
}

private final class LoomStickerPopover {
    private let picker: LoomScreenController?
    var onPick: ((TelegramMediaFile) -> Void)?

    init(_ context: AccountContext) {
        let interactions = EntertainmentInteractions(.stickers, peerId: context.peerId)
        let chat = StickersPanelChat()
        chat.update(interactions: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
        self.picker = StickersPanelController(context, mode: .intro, chat: chat)
        interactions.sendSticker = { [weak self] sticker, _, _, _ in
            self?.onPick?(sticker)
            self?.picker?.closePopover()
        }
    }

    func show(for anchor: Control) {
        guard let picker else { return }
        showPopover(for: anchor, with: picker, edge: .maxY, static: true)
    }
}

private final class LoomPeerStatusMedia: View {
    private let peerId: PeerId
    private let left: Bool
    private let selected: Bool
    private weak var context: AccountContext?
    private var control: PremiumStatusControl?
    private var resolved = false
    private let disposable = MetaDisposable()

    init(_ peerId: PeerId, left: Bool, selected: Bool, context: AccountContext) {
        self.peerId = peerId
        self.left = left
        self.selected = selected
        self.context = context
        super.init(frame: .zero)
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard !resolved, superview != nil, let context else { return }
        resolved = true
        if let peer = screenPeer() {
            set(peer)
        } else {
            disposable.set((context.account.postbox.loadedPeerWithId(peerId) |> deliverOnMainQueue).start(next: { [weak self] peer in
                self?.set(peer)
            }))
        }
    }

    private func screenPeer() -> Peer? {
        var view = superview
        while let current = view {
            if current is LoomView {
                return (LoomScreenController.owner(of: current)?.images as? LoomPeerAvatars)?.peer(peerId)
            }
            view = current.superview
        }
        return nil
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func set(_ peer: Peer) {
        guard let context else { return }
        let control = PremiumStatusControl.control(peer, account: context.account, inlinePacksContext: context.inlinePacksContext, left: left, isSelected: selected, cached: self.control, animated: false)
        if control !== self.control {
            self.control?.removeFromSuperview()
            if let control { addSubview(control) }
            self.control = control
        }
    }

    deinit {
        disposable.dispose()
    }
}

private extension Value {
    var localizedArgument: CVarArg {
        switch self {
        case let .int(value): return value
        case let .double(value): return value
        case let .bool(value): return value ? 1 : 0
        default: return text
        }
    }
}

final class LoomAudioObserver: NSObject, APDelegate {
    private let update: (Value) -> Void
    private weak var controller: APController?
    private var last: Value?

    init(_ update: @escaping (Value) -> Void) {
        self.update = update
    }

    static func messageId(_ key: String) -> MessageId? {
        let parts = key.split(separator: "_")
        guard parts.count == 3, let peer = Int64(parts[0]), let namespace = Int32(parts[1]), let id = Int32(parts[2]) else { return nil }
        return MessageId(peerId: PeerId(peer), namespace: namespace, id: id)
    }

    static func record(_ controller: APController?) -> Value {
        guard let song = controller?.currentSong else { return .record(["id": .string(""), "playing": .bool(false)]) }
        let id: MessageId?
        switch song.stableId {
        case let .message(message): id = message.id
        case let .maybeId(value): id = value.base as? MessageId
        default: id = nil
        }
        var playing = false
        if case .playing = song.state { playing = true }
        return .record(["id": .string(id.map(LoomMediaImages.key) ?? ""), "playing": .bool(playing)])
    }

    func attach(_ controller: APController?) {
        if self.controller !== controller {
            self.controller?.remove(listener: self)
            self.controller = controller
            controller?.add(listener: self)
        }
        publish()
    }

    private func publish() {
        let value = LoomAudioObserver.record(controller)
        guard value != last else { return }
        last = value
        update(value)
    }

    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func songDidStartPlaying(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) {}
    func audioDidCompleteQueue(for controller: APController, animated: Bool) { publish() }
}

private enum LoomPeerRecords {
    static func marks(_ peer: Peer) -> (badge: Value, mark: Value, markWidth: Value, leftMark: Value, trust: Value) {
        let id = String(peer.id.toInt64())
        var badge = "", mark = "", width = 16, left = ""
        if PremiumStatusControl.hasControl(peer, left: false) {
            if peer.emojiStatus != nil, !peer.isScam, !peer.isFake {
                mark = "peerStatus:\(id)"
                width = Int(PremiumStatusControl.controlSize(peer, false, left: false)?.width ?? 16)
            } else if peer.isVerified {
                badge = "icon.peerVerified"
            } else if peer.isScam {
                badge = "icon.peerScam"
            } else if peer.isFake {
                badge = "icon.peerFake"
            } else if peer.isPremium {
                badge = "icon.peerPremium"
            }
        }
        if PremiumStatusControl.hasControl(peer, left: true) {
            left = "peerStatus:\(id):left"
        }
        return (.string(badge), .string(mark), .int(width), .string(left), .string(PremiumStatusControl.accessibilityTrustLabel(peer) ?? ""))
    }
    static func avatars(_ call: LoomCall, _ context: AccountContext) -> LoomPeerAvatars? {
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return nil }
        if screen.media == nil { screen.media = context.loomMedia }
        if let avatars = screen.images as? LoomPeerAvatars { return avatars }
        let avatars = LoomPeerAvatars(account: context.account, fallback: screen.images)
        screen.images = avatars
        return avatars
    }

    static func record(_ view: PeerView, _ context: AccountContext) -> Value? {
        guard let peer = peerViewMainPeer(view) else { return nil }
        var online = false
        if let user = peer as? TelegramUser, user.botInfo == nil, let presence = view.peerPresences[peer.id] as? TelegramUserPresence {
            online = userPresenceText(presence, timeDifference: context.timeDifference, relativeTo: Int32(Date().timeIntervalSince1970)).1
        }
        let m = marks(peer)
        let monoforumMain = (peer as? TelegramChannel)?.linkedMonoforumId.flatMap { view.peers[$0] }
        let paid = peer.sendPaidMessageStars.map { LoomPeerAvatars.paidBadge($0.value.prettyNumber) }
        return shape.make([
            .string(LoomPeerAvatars.name(peer.id)),
            m.badge,
            .bool(peer.isBot),
            .bool(peer.isChannel),
            .bool(peer.isCommunity),
            .bool(peer.isFake),
            .bool(peer.isGroup || peer.isSupergroup),
            .string(String(peer.id.toInt64())),
            m.leftMark,
            m.mark,
            m.markWidth,
            .bool(peer.isMonoForum),
            .string(paid?.name ?? ""),
            .int(paid?.width ?? 0),
            .bool(peer.isPremium),
            .bool(peer.isScam),
            .string(stringStatus(for: view, context: context).status.string),
            .string(online ? "accent" : "secondary"),
            .string(peer.isMonoForum ? (monoforumMain?.displayTitle ?? peer.displayTitle) : peer.displayTitle),
            m.trust,
            .bool(peer is TelegramUser),
            .string(peer.addressName ?? ""),
            .bool(peer.isVerified),
        ])
    }

    private static let shape = LoomShape.builder(["avatar", "badge", "bot", "channel", "community", "fake", "group", "id", "leftMark", "mark", "markWidth", "monoforum", "paidBadge", "paidWidth", "premium", "scam", "status", "statusColor", "title", "trust", "user", "username", "verified"])
}
