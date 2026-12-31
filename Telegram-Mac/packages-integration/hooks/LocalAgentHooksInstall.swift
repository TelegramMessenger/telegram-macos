import ChatCore; import AppWiring
import ImageDecodeXPC
import Cocoa
import LoomAppKit; import Colors
import TelegramCallsCore
import GroupCallScreenUI
import TelegramCore
import InputView
import ChatUI
import ChatModeTypes
import ChatHistoryModel
import LockdownDialogs
import LocalAgent
import LockdownMode
import LoomCore
import LoomUI
import LoomTools
import LoomTelegram
import AssistantStudio
import LoomUpdates
import AIAssistantUI
import TelegramCoreBackend
import WebAppUI
import ChatListUI
import SettingsUI
import FeatureNavigation
import FeatureScreensUI
import ColorPalette
import InputDataUI
import SwiftSignalKit
import TelegramContext
import LocalAnimations
import TelegramUtils
import TelegramMedia
import CallsUI
import TelegramLinks
import ThemeSettings
import TelegramTheme
import AVFoundation
import StarsUI
import GalleryUI
import QrStudioUI
import OnDeviceSpeech
import ChatExportUI
import NewsUI
import ApiCredentials

private func localAgentResetInfo(_ info: String) -> ModalAlertData.RichText {
    let target = "dictator-telegram-permissions"
    let text = info + "\n\n[" + L.aiAssistant.setupStageOpenDictator + "](" + target + ")"
    return ModalAlertData.RichText(markdown: text, emphasis: "semibold", link: { contents in
        guard contents == target else { return nil }
        return inAppLink.callback(target, { _ in
            AIAssistantService.openHarness(section: "telegram")
        })
    })
}

private func awaitAgentPhotoUpload(_ update: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>) -> Signal<Bool, NoError> {
    let completed = update |> filter { if case .complete = $0 { return true }; return false } |> take(1)
    return (completed |> map { _ in true }) |> `catch` { _ in .single(false) }
}

private let agentProfileModes: [String: PeerMediaCollectionMode] = [
    "media": .photoOrVideo, "files": .file, "links": .webpage, "music": .music,
    "voice": .voice, "gifs": .gifs, "members": .members, "groups_in_common": .commonGroups,
    "stories": .stories, "gifts": .gifts, "polls": .polls,
]

func installLocalAgentHooks() {
    #if STABLE || APP_STORE
    DictatorInstaller.updatesSource = "dictator_release"
    #endif
    LocalAgentClient.serverRequirement = "identifier \"org.telegram.agent-harness\" and anchor apple generic and certificate leaf[subject.OU] = \"6N38VWS5BX\""
    var hooks = LocalAgentHooks(folderPredicate: { chatListFilterPredicate(for: $0, communityCategories: [:]) })
    #if !APP_STORE
    hooks.newsAccess = { context in
        switch newsFeedAvailability(appConfiguration: context.appConfiguration, isPremium: context.isPremium) {
        case .available: return .available
        case .needsPremium: return .needsPremium
        case .unavailable: return .unavailable
        }
    }
    hooks.updateStatus = localAgentUpdateStatus
    #endif
    hooks.miniApps = {
        MiniAppAgentBridge.list().map {
            LocalAgentMiniApp(id: $0.id, kind: $0.kind, title: $0.title, url: $0.url, bot: $0.bot, mainButton: $0.mainButton, secondaryButton: $0.secondaryButton, hasBackButton: $0.hasBackButton, hasSettings: $0.hasSettings, isFront: $0.isFront)
        }
    }
    hooks.runInMiniApp = { MiniAppAgentBridge.evaluate($0, body: $1, arguments: $2, pageWorld: $3, completion: $4) }
    hooks.readMiniAppText = { MiniAppAgentBridge.read($0, limit: $1) }
    hooks.pressInMiniApp = { id, control in MiniAppAgentControl(rawValue: control).map { MiniAppAgentBridge.press(id, control: $0) } ?? false }
    LoomAppDataAIAssistant.installSettings(in: &hooks) { camera in
        AVCaptureDevice.devices(for: camera ? .video : .audio).map { ($0.uniqueID, $0.localizedName) }
    }
    hooks.macLocation = localAgentMacLocation
    hooks.loomTool = LoomAgentScreens.call
    hooks.loomPrepare = loomScreenUpdates.prepareSources
    hooks.qrCode = localAgentQRCode
    hooks.audioPlayer = localAgentAudioPlayer
    hooks.lockdownFileRule = { lockdownFileRule($0, scope: $1) }
    hooks.confirmLockdownFileAction = { confirmLockdownFileAction($0, for: $1, scope: $2, title: $3, information: $4, action: $5, completion: $6) }

    registerForAccount(.localAgentOpenChat) { $0.openChat(peerId: $1.0, draft: $1.1) }
    AppActions.register(.localAgentConfirm) { localAgentConfirm($0, confirmation: $1.0, completion: $1.1) }
    AppActions.register(.localAgentCall) { context, input in
        _ = (phoneCall(context: context, peerId: input.0, isVideo: input.1) |> deliverOnMainQueue).startStandalone(next: { applyUIPCallResult($0) })
    }
    AppActions.register(.localAgentForumTopics) { context, peerId in
        let viewSignal: Signal<ChatListViewUpdate, NoError> = chatListViewForLocation(chatListLocation: .forum(peerId: peerId), location: .Initial(100, nil), filter: nil, account: context.account)
        return (viewSignal |> filter { !$0.list.isLoading }) |> map { $0.list.items.reversed() }
    }
    registerForAccount(.localAgentOpenLink) { context, url in
        execute(inapp: context.chatLink(url))
        context.activateAccountWindow()
    }
    registerForAccount(.localAgentSetPhoto, whenUnavailable: .single(false)) { context, input in
        awaitAgentPhotoUpload(uploadAvatarPhoto(context: context, peerId: input.0, path: input.1))
    }
    AppActions.register(.localAgentJoinVoiceChat) { context, input in
        openVoiceChat(context: context, peerId: input.0, current: input.1, callJoinPeerId: nil)
    }
    AppActions.register(.localAgentOpenInvoiceCheckout) { context, input in
        guard LoomScreens.present("payments.checkout", context: context, native: ["source": BotPaymentInvoiceSource.message(input.0), "invoice": input.1]) != nil else { return }
        context.activateAccountWindow()
    }
    AppActions.register(.localAgentAppAppearance) { context, _ in SettingsAgentAppearance.snapshot(context: context) }
    AppActions.register(.localAgentSetAppAppearance) { SettingsAgentAppearance.update(context: $0, mode: $1.0, fontSize: $1.1, bubbles: $1.2) }
    AppActions.register(.localAgentExportChatHtml, localAgentExportChatHtml)
    AppActions.register(.localAgentSetAppAccent) { context, index in
        (Signal<Void, NoError>.single(()) |> deliverOnMainQueue) |> mapToSignal { _ in SettingsAgentAppearance.applyAccent(context: context, index: index) }
    }
    AppActions.register(.localAgentAppearanceCommand) { localAgentAppearanceCommand($0, command: $1) }
    AppActions.register(.localAgentSetNightSchedule) { context, input in
        updateAutoNightSettingsInteractively(accountManager: context.sharedContext.accountManager) { $0.with(\.schedule, .timeSensitive(from: input.0, to: input.1)).with(\.systemBased, false) }
    }
    registerForAccount(.localAgentCurrentScreen, whenUnavailable: nil) { context, _ in currentAgentScreen(context) }
    registerForAccount(.localAgentUIRoots, whenUnavailable: nil) { context, _ in agentUIRoots(context) }
    AIAssistantChats.installChatActions(for: AccountContext.self)
    registerForAccount(.localAgentSetContactPhoto, whenUnavailable: .single(false)) { context, input in
        awaitAgentPhotoUpload(context.engine.contacts.updateContactPhoto(peerId: input.0, resource: input.1.map(avatarPhotoResource), videoResource: nil, videoStartTimestamp: nil, markup: nil, mode: input.2 ? .suggest : .custom, mapResourceToAvatarSizes: { mapResourceToAvatarSizes(engine: context.engine, resource: $0, representations: $1) }))
    }
    registerForAccount(.localAgentSwitchAccount) { context, _ in context.sharedContext.switchToAccount(id: context.account.id, action: nil) }
    AppActions.register(.localAgentShortcuts) { context, _ in AIAssistantChats.shortcutLibrary(context: context) }
    AppActions.register(.localAgentShortcutScreen) { AIAssistantChats.showShortcutScreen(context: $0, screen: $1) }
    AppActions.register(.localAgentRunShortcut) { AIAssistantChats.runShortcut(context: $0, id: $1.0, peer: $1.1, completion: $1.2) }
    registerForAccount(.localAgentScreenshot, whenUnavailable: .single(nil)) { localAgentScreenshot($0, includeAssistant: $1) }
    AppActions.register(.localAgentLoomApplied, localAgentLoomApplied)
    AppActions.register(.localAgentAddonTool) { context, input in
        guard let context = context as? AccountContext else {
            input.2(["ok": false, "error": "Telegram can't build add-ons without an active account", "kind": "unavailable"])
            return
        }
        TelegramLoomPlugins.addonTool(input.0, input.1, context: context, completion: input.2)
    }
    registerForAccount(.localAgentCallControl, whenUnavailable: nil, localAgentCallControl)
    registerForAccount(.localAgentVoiceChatControl, whenUnavailable: nil, localAgentVoiceChatControl)
    registerForAccount(.localAgentSearchSettings, whenUnavailable: .single([])) { context, query in
        SettingsAgentSearch.search(context: context, query: query) |> map { $0.map { LocalAgentSettingItem(id: $0.id, title: $0.title, path: $0.path) } }
    }
    registerForAccount(.localAgentOpenSetting, whenUnavailable: .single(false)) { SettingsAgentSearch.open(context: $0, id: $1) }
    registerForAccount(.localAgentReadDraft, whenUnavailable: .single(nil), localAgentReadDraft)
    registerForAccount(.localAgentOpenChatAtMessage) { context, id in
        context.focusChatMessage(id)
        context.activateAccountWindow()
    }
    registerForAccount(.localAgentSelectMessages, localAgentSelectMessages)
    registerForAccount(.localAgentOpenProfile) { context, input in
        PeerInfoSession.push(navigation: context.bindings.rootNavigation(), context: context, peerId: input.0, mediaMode: input.1.flatMap { agentProfileModes[$0] })
        context.activateAccountWindow()
    }
    registerForAccount(.localAgentGlobalSearch, localAgentGlobalSearch)
    registerForAccount(.localAgentShowFolder, localAgentShowFolder)
    registerForAccount(.localAgentShowArchive) { context, _ in localAgentShowArchive(context) }
    registerForAccount(.localAgentChatSearch) { context, input in
        context.withHistoryChat(peerId: input.0) { $0.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: true, query: input.1)) } }
    }
    registerForAccount(.localAgentAppIconsRead, whenUnavailable: .single(([], false))) { context, _ in localAgentAppIconsRead(context) }
    registerForAccount(.localAgentOpenMedia, whenUnavailable: .single(false), localAgentOpenMedia)
    registerForAccount(.localAgentOpenQrStudio) { context, peerId in
        context.activateAccountWindow()
        showQrStudio(context: context, peerId: peerId)
    }
    registerForAccount(.localAgentRecognizeText, whenUnavailable: .single(nil), localAgentRecognizeText)

    AIAssistantWidgetActions.install { (context: AccountContext, id) in
        context.focusChatMessage(id) { _ in true }
    }
    LocalAgentHooks.install(hooks)
}

private func localAgentExportChatHtml(_ context: any AccountContextProtocol, _ input: (EnginePeer.Id, String, LocalAgentHtmlExport)) {
    guard let path = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path else { return }
    let (peerId, title, export) = input
    let settings = ChatExportSettings(mediaTypes: export.media ? .all : [], sizeLimit: Int64(export.sizeLimitMB) * 1024 * 1024, path: path, fromTimestamp: export.from, untilTimestamp: export.until, lastMessages: export.lastMessages, encrypted: false)
    startChatExport(context: context, peerId: peerId, peerTitle: title, settings: settings)
    context.activateAccountWindow()
}

private func localAgentMacLocation() -> Signal<LocalAgentMacLocationResult, NoError> {
    requestUserLocation(accuracy: .street) |> map {
        switch $0 {
        case let .success(location):
            return .found(LocalAgentMacLocation(latitude: location.latitude, longitude: location.longitude, accuracy: location.accuracy))
        case .denied, .restricted: return .unavailable(L.localAgent.hooksInstallLocationDenied)
        case .disabled: return .unavailable(L.localAgent.hooksInstallLocationDisabled)
        case .notDetermined: return .unavailable(L.localAgent.hooksInstallLocationAwaitingPermission)
        case .wifiRequired: return .unavailable(L.localAgent.hooksInstallLocationNeedsWifi)
        }
    }
}

private func localAgentLoomApplied(_ context: any AccountContextProtocol, _ change: LocalAgentLoomChange) {
    let title = LoomScreenController.visible.first { $0.screenId == change.id }.map { $0.titleText ?? $0.defaultBarTitle } ?? ""
    let history = try? LoomAgentScreens.tools?.host.history(id: change.id)
    let shown = history.flatMap { h in h.versions.first { $0.version == h.current } }
    let summary = shown.map { $0.request.isEmpty ? $0.summary : $0.request } ?? ""
    AIAssistantChats.shared(context: context).designChanged(change, title: title, summary: summary)
}

private func localAgentQRCode(_ link: String) -> Signal<Data?, NoError> {
    let image = QRCode.image(link, ink: dayClassicPalette.text, paper: dayClassicPalette.background, emblem: theme.icons[.login_qr_cap], side: 768, scale: 1)
    return .single(image.flatMap { Platform.current.pngData($0) })
}

private func localAgentSelectMessages(_ context: AccountContext, _ input: (EnginePeer.Id, [EngineMessage.Id])) {
    guard let first = input.1.min() else { return }
    let focus = ChatFocusTarget(messageId: first, string: nil)
    context.withHistoryChat(peerId: input.0, focus: focus) { chat in
        chat.chatInteraction.update { $0.withSelectionState().withUpdatedSelectedMessages(Set(input.1)) }
        chat.chatInteraction.focusMessageId(nil, focus, .CenterEmpty)
    }
}

private func localAgentGlobalSearch(_ context: AccountContext, _ query: String) {
    guard let main = context.bindings.mainViewController else { return }
    let type = { main.chatList.focusSearch(animated: false, text: query) }
    main.showChatList()
    switch context.layout {
    case .single:
        context.bindings.rootNavigation().back()
        Queue.mainQueue().justDispatch(type)
    case .minimisize:
        context.bindings.needFullsize()
        Queue.mainQueue().justDispatch(type)
    default:
        type()
    }
    context.activateAccountWindow()
}

private func localAgentShowFolder(_ context: AccountContext, _ id: Int32?) {
    context.cancelGlobalSearch.set(true)
    context.mainShell?.selectChatFilter(id)
    context.activateAccountWindow()
}

private func localAgentShowArchive(_ context: AccountContext) {
    context.cancelGlobalSearch.set(true)
    guard let main = context.bindings.mainViewController else { return }
    main.showChatList()
    if context.layout == .single { context.bindings.rootNavigation().close(animated: true) }
    if PeerListSession.binding(main.navigation.controller)?.mode.groupId != .archive {
        if main.navigation.controller !== main.chatPage { main.navigation.close(animated: false) }
        main.chatList.open(with: .groupId(.archive))
    }
    context.activateAccountWindow()
}

private func localAgentOpenMedia(_ context: AccountContext, _ messageId: EngineMessage.Id) -> Signal<Bool, NoError> {
    (agentLoadMessage(context, messageId) |> deliverOnMainQueue) |> map { message -> Bool in
        guard let message, message.effectiveMedia.contains(where: { $0 is TelegramMediaImage || ($0 as? TelegramMediaFile)?.isVideo == true }) else { return false }
        context.activateAccountWindow()
        context.openGallery(.message(message))
        return true
    }
}

private func localAgentConfirm(_ context: any AccountContextProtocol, confirmation: LocalAgentConfirmation, completion: @escaping (LocalAgentPendingConfirmation.Outcome) -> Void) {
    let isAuthorized = LocalAgentPasscodeGate.shared.authorizationCheck()
    guard isAuthorized() else {
        completion(.declined)
        return
    }
    var answered = false
    let answer: (LocalAgentPendingConfirmation.Outcome) -> Void = { value in
        guard !answered else { return }
        answered = true
        guard value == .approved else {
            completion(value)
            return
        }
        let allowed = isAuthorized() && LockdownMode.effectiveRule(for: .assistant) != .never && confirmation.lockdownCategory.map { LockdownMode.effectiveRule(for: $0, scope: .extended) != .never } != false
        completion(allowed ? .approved : .declined)
    }
    let categories: [(LockdownMode.Category, LockdownMode.Scope)] = [(.assistant, .baseline)] + (confirmation.lockdownCategory.map { [($0, .extended)] } ?? [])
    if let (category, scope) = categories.first(where: { LockdownMode.effectiveRule(for: $0.0, scope: $0.1) == .never }) ?? categories.first(where: { LockdownMode.effectiveRule(for: $0.0, scope: $0.1) == .ask }) {
        if confirmation.handsOff {
            answer(.declined)
            return
        }
        Platform.current.application.activate(ignoringOtherApps: true)
        confirmLockdownCategory(for: context.window, category: category, scope: scope, title: confirmation.title, information: confirmation.text, action: confirmation.actionTitle, blockedInformation: L.lockdown.blockedAssistantAction, completion: { answer($0 ? .approved : .declined) })
        return
    }
    if !confirmation.botWebsite, AIAssistantChats.shared(context: context).confirm(confirmation, mainChat: {
        guard !context.isExternal, context.window.isKeyWindow, (context.window as? Window)?.isVisible == true, !LoomModals.has(in: context.window), !context.window.hasSheet else { return nil }
        return ChatController.binding(context.bindings.rootNavigation().controller)?.mode.customChatContents as? AIAssistantChatContents
    }, completion: answer) {
        return
    }
    LocalAgentRemoteConfirmation.prompt(LocalAgentPendingConfirmation(confirmation, timeout: 170), show: { decide in
        Platform.current.application.activate(ignoringOtherApps: true)
        let info = [confirmation.text, confirmation.oneTime?.text, confirmation.reset?.text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        var data = ModalAlertData(title: confirmation.title, info: info, ok: confirmation.actionTitle, mode: .confirm(text: L.alert.cancel, isThird: false))
        if confirmation.reset != nil { data.richInfo = localAgentResetInfo(info) }
        if let always = confirmation.always { data.options = [ModalAlertData.Option(string: always.label, isSelected: false)] }
        let window = LoomDocumentModal.windowRedirect?(context.window) ?? context.window
        if confirmation.draft != nil { window.makeKeyAndOrderFront(nil) }
        return showDismissableModalAlert(for: window, data: data, completion: { result in
            decide(true, confirmation.always != nil && result.selected[0] == true)
        }, cancel: {
            decide(false, false)
        }, onDeinit: {
            decide(false, false)
        })
    }, completion: answer)
}

#if !APP_STORE
private func localAgentUpdateStatus() -> Signal<[String: Any], NoError> {
    return (AppUpdater.stateSignal |> take(1)) |> map { state -> [String: Any] in
        switch state {
        case .nonInited, .initializing: return ["state": "checking"]
        case let .loading(item, _, _): return ["state": "downloading", "version": item.displayVersionString, "percent": state.downloadPercent]
        case let .unarchiving(item): return ["state": "preparing", "version": item.displayVersionString]
        case let .readyToInstall(item): return ["state": "ready", "version": item.displayVersionString, "note": "Downloaded and ready: Update Telegram on the app's update screen installs it and restarts Telegram."]
        case .installing: return ["state": "installing"]
        case .uptodate: return ["state": "up_to_date"]
        case let .failed(error): return ["state": "failed", "error": error.localizedDescription]
        }
    }
}
#endif

private func localAgentAppearanceCommand(_ context: any AccountContextProtocol, command: LocalAgentAppearanceCommand) -> Signal<LocalAgentAppearanceOutcome, NoError> {
    return (Signal<Void, NoError>.single(()) |> deliverOnMainQueue) |> mapToSignal { _ -> Signal<LocalAgentAppearanceOutcome, NoError> in
        let outcome: (String?) -> LocalAgentAppearanceOutcome = { $0.map { .failed($0) } ?? .done([:]) }
        switch command {
        case let .theme(id):
            return SettingsAgentAppearance.applyTheme(context: context, id: id) |> map { $0.error.map { .failed($0) } ?? .done($0.autoNightOff ? ["auto_night_turned_off": true] : [:]) }
        case let .accent(color, bubbles):
            return SettingsAgentAppearance.applyCustomAccent(context: context, accent: color, bubbles: bubbles) |> map(outcome)
        case let .wallpaper(wallpaper):
            let value: SettingsAgentWallpaper
            switch wallpaper {
            case .themeDefault: value = .themeDefault
            case .plain: value = .plain
            case let .colors(colors): value = .colors(colors)
            case let .cloud(slug, colors, intensity, blur): value = .cloud(slug: slug, colors: colors, intensity: intensity, blur: blur)
            case let .image(data, blur): value = .image(data, blur: blur)
            }
            return SettingsAgentAppearance.applyWallpaper(context: context, wallpaper: value) |> map(outcome)
        case let .nightTheme(id):
            return SettingsAgentAppearance.setNightTheme(context: context, id: id) |> map(outcome)
        case let .createTheme(spec):
            let newTheme = SettingsAgentNewTheme(name: spec.name, base: spec.base, dark: spec.dark, accent: spec.accent, bubbles: spec.bubbles, tint: SettingsAgentThemeTint(rawValue: spec.tint) ?? .soft, wallpaper: spec.wallpaper, colors: spec.colors)
            return SettingsAgentAppearance.createTheme(context: context, spec: newTheme) |> map { result in
                if let error = result.error { return .failed(error) }
                guard let created = result.theme else { return .failed(L.unscoped.unknownError) }
                var values: [String: Any] = ["id": created.id, "name": created.name, "applied": true]
                if let link = created.link { values["link"] = link }
                return .done(values)
            }
        case let .removeTheme(id):
            return SettingsAgentAppearance.removeTheme(context: context, id: id) |> map { $0.error.map { .failed($0) } ?? .done(["removed": $0.name ?? id]) }
        }
    }
}

private func localAgentScreenshot(_ context: AccountContext, includeAssistant: Bool) -> Signal<Data?, NoError> {
    let capture: Signal<Data?, NoError> = Signal { subscriber in
        let window = context.window
        let restore = includeAssistant ? {} : (floating.assistant?.hideForCapture() ?? {})
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let captured = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution])
            let image = captured ?? window.contentView.flatMap { view -> CGImage? in
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
                view.cacheDisplay(in: view.bounds, to: rep)
                return rep.cgImage
            }
            restore()
            var data = image.flatMap { Platform.current.pngData($0) }
            if let png = data, png.count > 8 * 1024 * 1024, let image {
                data = Platform.current.jpegData(image, quality: 0.85, preservingColorProfile: true)
            }
            subscriber.putNext(data)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }
    return capture |> runOn(.mainQueue())
}

private func localAgentAudioPlayer(_ context: any AccountContextProtocol, command: LocalAgentPlayerCommand?) -> LocalAgentPlayerState? {
    guard let context = context as? AccountContext, let controller = context.sharedContext.getAudioPlayer(), controller.account.id == context.account.id else { return nil }
    switch command {
    case .play: _ = controller.play()
    case .pause: _ = controller.pause()
    case .toggle: _ = controller.playOrPause()
    case .next: controller.next()
    case .previous: controller.prev()
    case let .seek(seconds): controller.set(seek: seconds)
    case let .speed(speed): controller.baseRate = speed
    case .none: break
    }
    guard let song = controller.currentSong else { return nil }
    var kind = "music"
    var peerId: EnginePeer.Id?
    var messageId: Int32?
    if case let .song(message) = song.entry {
        peerId = message.id.peerId
        messageId = message.id.namespace == Namespaces.Message.Cloud ? message.id.id : nil
        if let file = message.anyMedia as? TelegramMediaFile {
            kind = file.isInstantVideo ? "video_message" : file.isVoice ? "voice" : "music"
        }
    }
    let (position, duration): (Double, Double)
    switch song.state {
    case let .playing(current, total, _), let .paused(current, total, _): (position, duration) = (current, total)
    default: (position, duration) = (song.status.timestamp, song.status.duration)
    }
    return LocalAgentPlayerState(kind: kind, title: song.songName, performer: song.performerName, isPlaying: controller.isPlaying, position: position, duration: duration.isFinite ? duration : 0, speed: controller.baseRate, peerId: peerId, messageId: messageId, hasNext: controller.nextEnabled, hasPrevious: controller.prevEnabled)
}

private func localAgentCallControl(_ context: AccountContext, command: LocalAgentCallCommand?) -> LocalAgentCallState? {
    guard let session = context.sharedContext.getCrossAccountCallSession(), session.account.id == context.account.id else { return nil }
    var current: CallState?
    _ = (session.state |> take(1)).start(next: { current = $0 })
    guard let state = current else { return nil }
    let status: String
    var seconds: Double?
    switch state.state {
    case .waiting, .ringing, .requesting: status = "ringing"
    case .connecting: status = "connecting"
    case let .active(start, _, _): status = "active"; seconds = max(0, CFAbsoluteTimeGetCurrent() - start)
    case let .reconnecting(start, _, _): status = "reconnecting"; seconds = max(0, CFAbsoluteTimeGetCurrent() - start)
    case .terminating, .terminated: status = "ending"
    }
    var muted = state.isMuted
    var camera = { if case .active = state.videoState { return true }; return false }()
    var screen = state.isScreenCapture
    switch command {
    case .mute?: session.mute(); muted = true
    case .unmute?: session.unmute(); muted = false
    case .cameraOn?: session.requestVideo(); camera = true
    case .cameraOff?: session.disableVideo(); camera = false
    case .screenOn?: if !screen { session.toggleScreenCapture(); screen = true }
    case .screenOff?: session.disableScreenCapture(); screen = false
    case .hangUp?: _ = session.hangUpCurrentCall(false).start(); return nil
    case nil: break
    }
    return LocalAgentCallState(status: status, peerId: session.peerId, isOutgoing: session.isOutgoing, isMuted: muted, camera: camera, screen: screen, seconds: seconds)
}

private func localAgentVoiceChatControl(_ context: AccountContext, command: LocalAgentVoiceChatCommand?) -> LocalAgentVoiceChatState? {
    guard let groupCall = context.sharedContext.getCrossAccountGroupCall(), groupCall.call.account.id == context.account.id else { return nil }
    let call = groupCall.call
    var current: PresentationGroupCallState?
    _ = (call.state |> take(1)).start(next: { current = $0 })
    guard let state = current else { return nil }
    var muted = state.muteState != nil
    var raised = state.raisedHand
    switch command {
    case .mute?: call.setIsMuted(action: .muted(isPushToTalkActive: false)); muted = true
    case .unmute?: call.setIsMuted(action: .unmuted); muted = false
    case .raiseHand?: call.raiseHand(); raised = true
    case .lowerHand?: call.lowerHand(); raised = false
    case .leave?: _ = call.leave(terminateIfPossible: false).start(); return nil
    case nil: break
    }
    return LocalAgentVoiceChatState(title: state.title ?? call.peer?.displayTitle, peerId: call.peerId, isMuted: muted, canUnmute: state.muteState?.canUnmute ?? true, raisedHand: raised)
}

private func localAgentReadDraft(_ context: AccountContext, peerId: EnginePeer.Id) -> Signal<LocalAgentDraft?, NoError> {
    let live: Signal<LocalAgentDraft?, NoError> = (Signal<Void, NoError>.single(()) |> deliverOnMainQueue) |> map { _ -> LocalAgentDraft? in
        guard !context.isExternal, let chat = ChatController.binding(context.bindings.rootNavigation().controller), chat.chatLocation.peerId == peerId, chat.mode == .history, chat.context.account.id == context.account.id else { return nil }
        let presentation = chat.chatInteraction.presentation
        let state = presentation.interfaceState
        return LocalAgentDraft(text: presentation.effectiveInput.inputText, isOpen: true, editingMessageId: state.editState?.message.id.id, replyToMessageId: state.replyMessageId?.messageId.id)
    }
    return live |> mapToSignal { draft -> Signal<LocalAgentDraft?, NoError> in
        if let draft { return .single(draft) }
        return (context.engine.peers.getOpaqueChatInterfaceState(peerId: peerId, threadId: nil) |> deliverOnMainQueue) |> map { opaque -> LocalAgentDraft? in
            let state = ChatInterfaceState.parse(opaque, in: .init(account: context.peerId, peer: peerId, thread: nil), of: context.engine)
            return LocalAgentDraft(text: state?.inputState.inputText ?? "", isOpen: false, editingMessageId: state?.editState?.message.id.id, replyToMessageId: state?.replyMessageId?.messageId.id)
        }
    }
}

private func localAgentAppIconsRead(_ context: AccountContext) -> Signal<(icons: [LocalAgentAppIcon], premium: Bool), NoError> {
    let isPremium = context.isPremium
    let defaultName = TelegramApplicationIcons.Icon.defaultIconName
    return combineLatest(context.dockControl.icons |> take(1), dockSettings(accountManager: context.sharedContext.accountManager) |> take(1)) |> map { icons, settings in
        let selected = settings.iconSelected ?? defaultName
        var list = icons.icons.compactMap { icon -> LocalAgentAppIcon? in
            icon.file.fileName.map { LocalAgentAppIcon(file: $0, premium: icon.isPremium, selected: $0 == selected) }
        }
        if !list.contains(where: { $0.file == defaultName }) {
            list.insert(LocalAgentAppIcon(file: defaultName, premium: false, selected: selected == defaultName), at: 0)
        }
        return (list, isPremium)
    }
}

private func localAgentRecognizeText(_ context: AccountContext, messageId: EngineMessage.Id) -> Signal<LocalAgentRecognition?, NoError> {
    guard #available(macOS 10.15, *) else { return .single(nil) }
    let resources = context.engine.resources
    return agentLoadMessage(context, messageId) |> mapToSignal { message -> Signal<LocalAgentRecognition?, NoError> in
        guard let message, let image = message.effectiveMedia.compactMap({ $0 as? TelegramMediaImage }).first, let representation = largestImageRepresentation(image.representations) else { return .single(nil) }
        let reference = ImageMediaReference.message(message: MessageReference(message), media: image).resourceReference(representation.resource)
        let loaded = Signal<EngineMediaResource.ResourceData, NoError> { subscriber in
            let fetch = resources.fetch(reference: reference, userLocation: .peer(message.id.peerId), userContentType: .image).start()
            let data = (resources.data(resource: EngineMediaResource(representation.resource)) |> filter { $0.isComplete } |> take(1)).start(next: {
                subscriber.putNext($0)
                subscriber.putCompletion()
            })
            return ActionDisposable { fetch.dispose(); data.dispose() }
        }
        return (loaded |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))) |> mapToSignal { data -> Signal<LocalAgentRecognition?, NoError> in
            guard let imageData = data.read(), let source = remoteImageSourceCreateWithData(imageData), let cgImage = remoteImageSourceCreateImageAtIndex(source, 0, nil) else { return .single(nil) }
            let recognized: Signal<TextRecognizing.Result?, NoError> = (TextRecognizing.recognize(cgImage, engine: context.engine, stableId: image.imageId, failsWhenUnavailable: true) |> map(Optional.init)) |> `catch` { _ in .single(nil) }
            return recognized |> mapToSignal { result -> Signal<LocalAgentRecognition?, NoError> in
                guard let result else { return .single(nil) }
                if case let .finish(_, text, barcodes) = result {
                    return .single(LocalAgentRecognition(lines: text.map(\.text), codes: barcodes.map(\.payload)))
                }
                return .complete()
            }
        }
    }
}

private func currentAgentScreen(_ context: AccountContext) -> LocalAgentScreenState {
    let navigation = context.bindings.rootNavigation()
    let top = LoomModals.controllers(in: context.window).last
    let modal = (top as? LoomScreenModal)?.currentPage ?? (top as? LoomScreenHost)
    let controller: LoomScreenHost = modal ?? (isEmptyChatPane(navigation.controller) ? context.bindings.mainViewController?.root : nil) ?? navigation
    let screen = controller.agentScreen
    let contextNames = agentContextNames(controller, navigation: navigation, modal: modal)
    return LocalAgentScreenState(kind: screen.kind, title: screen.title, peerId: screen.subjectId.map { EnginePeer.Id($0) }, visibleMessageIds: screen.visibleItems.map { EngineMessage.Id(peerId: EnginePeer.Id($0.container), namespace: $0.group, id: $0.id) }, visibleText: screen.visibleText, isModal: modal != nil, contextNames: contextNames)
}

private func agentContextNames(_ controller: LoomScreenHost, navigation: LoomNavigationHost, modal: LoomScreenHost?) -> [String] {
    let shown = forwardedAgentControllers(controller)
    var names = shown.flatMap(agentScreenContextNames)
    if (shown + [modal ?? navigation.controller]).contains(where: { AIAssistantProtectedScreens.contains($0) }) {
        names.append(AIAssistantProtectedScreens.screenName)
    }
    return names
}

private func forwardedAgentControllers(_ controller: LoomScreenHost) -> [LoomScreenHost] {
    var chain: [LoomScreenHost] = []
    var next: LoomScreenHost? = controller
    while let current = next, chain.count < 8, !chain.contains(where: { $0 === current }) {
        chain.append(current)
        next = MainShellSession.binding(current)?.tabController.current ?? (current as? LoomNavigationHost)?.controller
    }
    return chain
}

private func agentScreenContextNames(_ controller: LoomScreenHost) -> [String] {
    var names = [String(reflecting: type(of: controller))]
    let screenId = (controller as? LoomScreenController)?.screenId
    if let screenId {
        names.append(screenId.replacingOccurrences(of: ".", with: "_"))
    }
    return names
}

private func agentUIRoots(_ context: AccountContext) -> LocalAgentUIRoots {
    let window = context.window
    let navigation = context.bindings.rootNavigation()
    let modals = LoomModals.controllers(in: window)
    let screen = modals.last?.agentScreen ?? ((isEmptyChatPane(navigation.controller) ? context.bindings.mainViewController?.root : nil) ?? navigation).agentScreen
    var path = modals.map { String(reflecting: type(of: $0)) }
    path.append(String(reflecting: type(of: navigation.controller)))
    if modals.contains(where: { AIAssistantProtectedScreens.contains($0) }) || AIAssistantProtectedScreens.contains(navigation.controller) {
        path.append(AIAssistantProtectedScreens.screenName)
    }
    var excluded: [NSObject] = []
    if let chat = ChatController.binding(navigation.controller), chat.mode.customChatContents is AIAssistantChatContents {
        excluded.append(navigation.controller.view)
    }
    let menus = NSApp.windows.filter { other in
        guard other !== window, other.isVisible, other is Window, other.level.rawValue > window.level.rawValue else {
            return false
        }
        let name = String(reflecting: type(of: other))
        return !name.hasPrefix("AIAssistantUI.") && !name.contains("AIFloating")
    }
    let sheets = window.sheets.filter(\.isVisible)
    let words = [L.modal.send, L.chat.inputDelete, L.chatList.contextDelete, L.chatList.contextClearHistory, L.chat.contextClearHistory, L.chatList.contextLeaveGroup, L.peerInfo.blockUser, L.peerInfo.report, L.confirm.delete].filter { !$0.isEmpty }
    return LocalAgentUIRoots(windows: [window] + sheets + menus, dialog: modals.last?.view, excluded: excluded, screen: path, title: screen.title ?? screen.kind.replacingOccurrences(of: "_", with: " "), locked: AIFloatingAssistant.isLocked, words: words)
}

private var floating = AIFloatingSlot<AIFloatingAssistant>()
private var floatingAssistantRequest = 0

func deactivateFloatingAssistant() {
    floatingVisibilityDisposable.set(nil)
    floatingAssistantRequest += 1
    floating.assistant = nil
    agentBackgroundAccountsDisposable.set(nil)
    agentPendingBackgroundAccounts.removeAll()
    for id in agentBackgroundContexts.keys {
        LocalAgentActionService.shared.detach(background: String(id))
        AIAssistantChats.detachBackground(account: id)
    }
    agentBackgroundContexts.removeAll()
}

func openAIAssistantChat(_ context: AccountContext, contents selected: AIAssistantChatContents? = nil, animated: Bool = true, draft: String? = nil) {
    let contents = selected ?? AIAssistantChatContents.shared(context: context)
    let initialAction = draft.map { ChatInitialAction.inputText(text: ChatTextInputState(inputText: $0), behavior: .automatic) }
    defer {
        if draft != nil {
            context.window.makeKeyAndOrderFront(nil)
            context.window.applyResponderIfNeeded()
        }
    }
    let navigation = context.bindings.rootNavigation()
    if let current = ChatController.binding(navigation.controller), current.mode.customChatContents === contents {
        if let initialAction {
            current.chatInteraction.invokeInitialAction(action: initialAction)
        } else {
            Logger.shared.log("AIAssistant", "open \(contents.conversationId): already shown")
        }
        return
    }
    let controller = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(context.peerId.toInt64()))], native: ["contents": contents, "action": initialAction as Any]) as! LoomScreenController
    Logger.shared.log("AIAssistant", "open \(contents.conversationId)\(initialAction != nil ? " with draft" : ""): push over \(type(of: navigation.controller))")
    navigation.replacing { navigation.push(controller, animated, clearStack: true) }
    watchAIAssistantPush(navigation, controller: controller, conversation: contents.conversationId)
    DispatchQueue.main.async {
        AIAssistantChats.updateSidebar?(context, false)
    }
}

private func watchAIAssistantPush(_ navigation: LoomNavigationHost, controller: LoomScreenHost, conversation: Int32) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak navigation, weak controller] in
        guard let navigation, let controller, navigation.controller !== controller, let chat = ChatController.binding(controller) else {
            return
        }
        let current = navigation.controller
        let currentConversation = (ChatController.binding(current)?.mode.customChatContents as? AIAssistantChatContents)?.conversationId
        Logger.shared.log("AIAssistant", "open \(conversation): not shown after 3 s, waiting for [\(chat.pendingReadyInputs.joined(separator: ", "))], current \(type(of: current))\(currentConversation.map { " (conversation \($0))" } ?? ""), key window \(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none")")
    }
}

private func agentLoadMessage(_ context: AccountContext, _ messageId: EngineMessage.Id) -> Signal<EngineRawMessage?, NoError> {
    context.engine.messages.loadChatMessage(messageId) |> `catch` { _ in .single(nil) }
}

private let agentBackgroundAccountsDisposable = MetaDisposable()
private var agentBackgroundContexts: [Int64: AccountContext] = [:]
private var agentPendingBackgroundAccounts: [Int64: AccountRecordId] = [:]
private var agentKnownAccounts = Set<Int64>()

private func attachAgentBackgroundAccounts(current: AccountContext) {
    let service = LocalAgentActionService.shared
    let currentId = current.peerId.toInt64()
    agentPendingBackgroundAccounts.removeValue(forKey: currentId)
    if let previous = agentBackgroundContexts.removeValue(forKey: currentId) {
        service.detach(background: String(previous.peerId.toInt64()))
        AIAssistantChats.detachBackground(account: previous.peerId.toInt64())
    }
    let attached = service.backgroundAccounts
    for (id, context) in agentBackgroundContexts where !attached.contains(String(id)) {
        service.attach(background: context)
    }
    agentBackgroundAccountsDisposable.set((current.sharedContext.activeAccounts |> deliverOnMainQueue).startStrict(next: { [weak current] accounts in
        guard let current else {
            return
        }
        let active = Set(accounts.accounts.map { $0.1.peerId.toInt64() })
        let removed = agentKnownAccounts.subtracting(active)
        agentKnownAccounts = active
        if !removed.isEmpty {
            LocalAgentAccountLifecycle.accountsRemoved(removed)
        }
        let others = accounts.accounts.map(\.1).filter { $0.peerId.toInt64() != currentId }
        let keep = Set(others.map { $0.peerId.toInt64() })
        agentPendingBackgroundAccounts = agentPendingBackgroundAccounts.filter { keep.contains($0.key) }
        for (id, _) in agentBackgroundContexts where !keep.contains(id) {
            agentBackgroundContexts.removeValue(forKey: id)
            service.detach(background: String(id))
            AIAssistantChats.detachBackground(account: id)
        }
        for account in others where agentBackgroundContexts[account.peerId.toInt64()]?.account.id != account.id && agentPendingBackgroundAccounts[account.peerId.toInt64()] != account.id {
            let id = account.peerId.toInt64()
            agentPendingBackgroundAccounts[id] = account.id
            let sharedContext = current.sharedContext
            let window = current.window
            _ = (TelegramEngine(account: account).initialContextData() |> deliverOnMainQueue).startStandalone(next: { initialData in
                guard agentPendingBackgroundAccounts[id] == account.id else {
                    return
                }
                agentPendingBackgroundAccounts.removeValue(forKey: id)
                let context = AccountContext(sharedContext: sharedContext, window: window, account: account, isExternal: true, initialData: initialData)
                agentBackgroundContexts[id] = context
                service.attach(background: context)
                AIAssistantChats.attachBackground(account: id, basePath: account.basePath)
            })
        }
    }))
}

private let floatingLockDisposable = MetaDisposable()
private let floatingVisibilityDisposable = MetaDisposable()
private var pairingActiveObserver: NSObjectProtocol?

private func deliverToActiveAccount(_ context: AccountContext, accountPeerId: Int64, _ deliver: @escaping (AccountRecordId, Account) -> Void) {
    _ = (context.sharedContext.activeAccounts |> take(1) |> deliverOnMainQueue).startStandalone(next: { accounts in
        if let (id, account, _) = accounts.accounts.first(where: { $0.1.peerId.toInt64() == accountPeerId }) {
            deliver(id, account)
        }
    })
}

func activateAIAssistant(context: AccountContext) {
    let service = AIAssistantService.shared
    AIAssistantChats.activate(context: context)
    attachAgentBackgroundAccounts(current: context)
    floating.follow(context)
    let visible: Signal<Bool, NoError> = combineLatest(service.enabled, service.connection |> map { $0 != .notRunning } |> distinctUntilChanged) |> map { $0 && $1 } |> distinctUntilChanged |> deliverOnMainQueue
    floatingVisibilityDisposable.set(visible.start(next: { [weak context] shown in
        guard let context else { return }
        floatingAssistantRequest += 1
        if shown {
            guard floating.assistant == nil else { return }
            let request = floatingAssistantRequest
            performAfterNextFrameCommit { [weak context] in
                guard let context, request == floatingAssistantRequest, floating.assistant == nil else { return }
                floating.assistant = AIFloatingAssistant(context: context, window: context.window)
            }
        } else {
            floating.assistant = nil
        }
    }))
    if let locked = (Platform.current.application.delegate as? AppDelegate)?.isPasscodeLocked {
        floatingLockDisposable.set((locked |> deliverOnMainQueue).start(next: {
            AIFloatingAssistant.isLocked = $0
            if $0 { LoomAgentScreens.tools?.clearRecordings() }
        }))
    }
    service.presentPairingRequest = { [weak context] in
        guard let context else { return false }
        func restoreWindow() {
            Platform.current.application.activate(ignoringOtherApps: true)
            context.window.deminiaturize(nil)
            context.window.makeKeyAndOrderFront(nil)
        }
        if LoomModals.controllers(in: context.window).contains(where: { ($0 as? LoomScreenModal)?.screen.screenId == "ai.connect" }) {
            restoreWindow()
            return true
        }
        if (Platform.current.application.delegate as? AppDelegate)?.deferUntilPasscodeUnlock({ AIAssistantService.shared.refreshPairingPrompt(force: true) }) == true { return false }
        guard let controller = LoomScreens.modal("ai.connect", context: context) else { return false }
        restoreWindow()
        _ = Platform.current.application.requestUserAttention(.informational)
        LoomScreens.present(controller, for: context.window)
        return true
    }
    if pairingActiveObserver == nil {
        pairingActiveObserver = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.didBecomeActive), object: nil, queue: .main) { _ in
            AIAssistantService.shared.refreshPairingPrompt(force: true)
        }
    }
    service.relaunchHarness = {
        guard let url = Platform.current.workspace.urlForApplication(withBundleIdentifier: "org.telegram.agent-harness") else { return }
        Platform.current.workspace.launchApplication(at: url, activates: false, addsToRecentItems: false)
    }
    service.start()
    service.refreshPairingPrompt(force: true)
    AIAssistantChats.observeUsage(context: context)
    func routeConversation(_ context: AccountContext?, chat: String?, onMain: Bool = true, _ handle: @escaping (AccountContext, (account: Int64, conversation: Int32)?) -> Void) {
        let run = { [weak context] in
            guard let context else { return }
            handle(context, chat.flatMap(AIAssistantConversation.parse))
        }
        if onMain { Queue.mainQueue().async(run) } else { run() }
    }
    LocalAgentActionService.shared.onAssistantMessage = { [weak context] text, widget, file, chat, about in
        routeConversation(context, chat: chat) { context, key in
            if let about, key == nil || key?.account == context.peerId.toInt64(), let own = AIAssistantChats.shared(context: context).store.conversation(peer: about) {
                AIAssistantChats.shared(context: context).receive(text, widget: widget, file: file, conversation: own.id)
                return
            }
            guard let receiver = AIAssistantChats.receiver(of: chat) else { return }
            guard let key, key.account != context.peerId.toInt64() else {
                AIAssistantChats.shared(context: context).receive(text, widget: widget, file: file, conversation: receiver)
                return
            }
            deliverToActiveAccount(context, accountPeerId: key.account) { id, account in
                AIAssistantChatContents.deliver(text, widget: widget, file: file, account: id, peer: key.account, basePath: account.basePath, conversation: receiver)
            }
        }
    }
    LocalAgentActionService.shared.onProjectBubble = { [weak context] project, done in
        guard let context else {
            done(.failure(AIAssistantProjectBubble.Failure("Telegram can't show add-on projects without an active account")))
            return
        }
        TelegramLoomPlugins.projectBubble(project, context: context, completion: done)
    }
    LocalAgentActionService.shared.onAgentMessage = { [weak context] message in
        routeConversation(context, chat: message.chat) { context, key in
            guard let key, key.account != context.peerId.toInt64() else {
                AIAssistantChats.shared(context: context).receive(message)
                return
            }
            deliverToActiveAccount(context, accountPeerId: key.account) { id, account in
                AIAssistantChatContents.deliver(message, account: id, peer: key.account, basePath: account.basePath)
            }
        }
    }
    LocalAgentActionService.shared.onAgentAction = { [weak context] chat, action, params in
        routeConversation(context, chat: chat, onMain: false) { context, key in
            guard let key, key.account == context.peerId.toInt64() else { return }
            AIAssistantChats.shared(context: context).agentDidPerform(action, params: params, conversation: key.conversation)
        }
    }
    LocalAgentActionService.shared.onGoalProgress = { [weak context] params in
        routeConversation(context, chat: params["chat"] as? String) { context, key in
            guard let key, key.account == context.peerId.toInt64(), let receiver = AIAssistantChats.receiver(of: params["chat"] as? String, isProgress: true) else { return }
            AIAssistantChats.shared(context: context).goalProgress(params, conversation: receiver)
        }
    }
    LocalAgentActionService.shared.onTaskProgress = { [weak context] params in
        routeConversation(context, chat: params["chat"] as? String) { context, key in
            guard let receiver = AIAssistantChats.receiver(of: params["chat"] as? String, isProgress: true) else { return }
            if let key, key.account != context.peerId.toInt64() {
                if let owner = agentBackgroundContexts[key.account] {
                    AIAssistantChats.taskProgress(params, account: owner.account.id, conversation: receiver)
                }
                return
            }
            AIAssistantChats.shared(context: context).taskProgress(params, conversation: receiver)
        }
    }
    TeleharnessUpdater.shared.watch(context: context)
    #if DEBUG
    runAIAssistantSelfTest(context: context)
    #endif
}

private func teleharnessUpdateLocation(_ internalUrl: String) -> (username: String, messageId: Int32)? {
    guard let url = URL(string: internalUrl), let host = url.host, ["t.me", "telegram.me"].contains(host) else { return nil }
    let parts = url.path.split(separator: "/").map(String.init)
    guard parts.count == 2, !parts[0].isEmpty, let messageId = Int32(parts[1]) else { return nil }
    return (parts[0], messageId)
}

private func teleharnessHandOffFolders(socketPath: String) -> [URL] {
    var folders: [URL] = []
    if !socketPath.isEmpty {
        folders.append(URL(fileURLWithPath: socketPath).deletingLastPathComponent().appendingPathComponent("updates/from-telegram", isDirectory: true))
    }
    if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: LocalAgentClient.appGroup) {
        folders.append(group.appendingPathComponent("teleharness-updates", isDirectory: true))
    }
    return folders
}

private func teleharnessHandOffCopy(path: String, build: Int, folders: [URL]) -> String {
    let manager = FileManager.default
    let name = "Dictator-\(build).app.zip"
    if folders.contains(where: { $0.appendingPathComponent(name).path == path }) { return path }
    var handed: String?
    for folder in folders {
        try? manager.removeItem(at: folder)
        guard handed == nil else { continue }
        let target = folder.appendingPathComponent(name)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        if (try? manager.copyItem(at: URL(fileURLWithPath: path), to: target)) != nil { handed = target.path }
    }
    return handed ?? path
}

private enum TeleharnessUpdateStep {
    case upToDate
    case refused(String)
    case unusable(Int, String)
    case offered(Int)
    case progress(Int, Int, Int)
    case finished(Int, String)
}

private final class TeleharnessUpdater {
    static let shared = TeleharnessUpdater()
    private static var source: String { DictatorInstaller.updatesSource }
    private static let stallTimeout: Double = 120
    private static let retryDelays: [Double] = [30, 60, 120, 300, 900]

    private let disposable = MetaDisposable()
    private let workQueue = Queue(name: "TeleharnessUpdate")
    private let reportQueue = Queue(name: "TeleharnessUpdateReports")
    private weak var context: AccountContext?
    private var timer: SwiftSignalKit.Timer?
    private var stall: SwiftSignalKit.Timer?
    private var retry: SwiftSignalKit.Timer?
    private var checking = false
    private var handingOver = false
    private var downloading: Int?
    private var failures = 0
    private var reportedPercent = -1
    private var downloaded: (build: Int, path: String)?

    private func log(_ text: String) { Logger.shared.log("Dictator update", text) }

    private func startTimer(_ slot: inout SwiftSignalKit.Timer?, timeout: Double, repeat repeats: Bool = false, _ block: @escaping () -> Void) {
        slot?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: timeout, repeat: repeats, completion: block, queue: .mainQueue())
        slot = timer
        timer.start()
    }

    func watch(context: AccountContext) {
        self.context = context
        LocalAgentActionService.shared.onAppUpdateCheck = { [weak self] in
            Queue.mainQueue().async { self?.check(reason: "Dictator asked") }
        }
        let account = context.account
        LocalAgentActionService.shared.onAssetFetch = { DictatorAssetFetcher.shared.serve($0, account: account, client: LocalAgentActionService.shared.client) }
        DictatorAssetFetcher.shared.resumePending(account: account)
        guard timer == nil else { return }
        startTimer(&timer, timeout: 6 * 60 * 60, repeat: true) { [weak self] in self?.check(reason: "every 6 h") }
        Queue.mainQueue().after(30) { [weak self] in self?.check(reason: "launch") }
    }

    private func check(reason: String) {
        let client = LocalAgentActionService.shared.client
        guard let context else { return }
        guard !checking else { log("\(reason): a check is already running"); return }
        guard client.isAvailable else { log("\(reason): Dictator isn't connected"); return }
        retry?.invalidate()
        retry = nil
        checking = true
        reportedPercent = -1
        log("checking (\(reason))")
        let account = context.account
        let downloaded = self.downloaded
        let signal: Signal<TeleharnessUpdateStep, InternalUpdaterError> = DictatorChannel.appcast(account: account, source: TeleharnessUpdater.source)
            |> timeout(60.0, queue: .concurrentDefaultQueue(), alternate: .fail(.xmlLoad))
            |> deliverOn(workQueue)
            |> mapToSignal { data -> Signal<TeleharnessUpdateStep, InternalUpdaterError> in
                Logger.shared.log("Dictator update", "update list: \(data.count) bytes, offering it to Dictator")
                let wanted: (build: Int, internalUrl: String)
                switch client.offerAppUpdate(appcast: String(decoding: data, as: UTF8.self)) {
                case let .failure(error): return .single(.refused(error.text))
                case .success(nil): return .single(.upToDate)
                case let .success(value?): wanted = value
                }
                guard let location = teleharnessUpdateLocation(wanted.internalUrl) else { return .single(.unusable(wanted.build, wanted.internalUrl)) }
                if let downloaded, downloaded.build == wanted.build, FileManager.default.fileExists(atPath: downloaded.path) {
                    return .single(.finished(wanted.build, downloaded.path))
                }
                let download = downloadAppUpdate(account: account, source: location.username, messageId: location.messageId) |> map { result -> TeleharnessUpdateStep in
                    switch result {
                    case let .started(total): return .progress(wanted.build, 0, total)
                    case let .progress(current, total): return .progress(wanted.build, current, total)
                    case let .finished(path): return .finished(wanted.build, path)
                    }
                }
                return Signal<TeleharnessUpdateStep, InternalUpdaterError>.single(.offered(wanted.build)) |> then(download)
            }
            |> deliverOnMainQueue
        disposable.set(signal.start(next: { [weak self] in self?.handle($0) }, error: { [weak self] error in
            guard let self else { return }
            let message: String
            switch error {
            case .xmlLoad: message = "the update list couldn't be loaded"
            case .archiveLoad: message = "the update file couldn't be loaded"
            case .generic: message = "the update couldn't be loaded"
            }
            self.fail(build: self.downloading, message)
        }, completed: { [weak self] in self?.completed() }))
    }

    private func handle(_ step: TeleharnessUpdateStep) {
        switch step {
        case .upToDate:
            failures = 0
            log("Dictator has nothing newer to take")
        case let .refused(message):
            log("Dictator didn't take the update list: \(message)")
        case let .unusable(build, link):
            log("build \(build) has no file link Telegram can open: \(link)")
            report(build: build, error: "the update has no file link Telegram can open")
        case let .offered(build):
            downloading = build
            log("downloading Dictator \(build)")
            armStall(build: build)
        case let .progress(build, current, total):
            downloading = build
            armStall(build: build)
            let percent = total > 0 ? min(100, current * 100 / total) : 0
            guard percent != reportedPercent else { return }
            if reportedPercent < 0 || percent / 10 != reportedPercent / 10 { log("Dictator \(build): \(percent)% of \(total) bytes") }
            reportedPercent = percent
            let client = LocalAgentActionService.shared.client
            reportQueue.async { _ = client.reportAppUpdateProgress(build: build, current: current, total: total) }
        case let .finished(build, path):
            stall?.invalidate()
            stall = nil
            downloading = nil
            handOver(build: build, path: path)
        }
    }

    private func handOver(build: Int, path: String) {
        handingOver = true
        log("downloaded Dictator \(build), handing it over")
        let client = LocalAgentActionService.shared.client
        reportQueue.async { [weak self] in
            let handed = teleharnessHandOffCopy(path: path, build: build, folders: teleharnessHandOffFolders(socketPath: client.socketPath))
            let result = client.handAppUpdate(path: handed, build: build)
            Queue.mainQueue().async { self?.handedOver(build: build, path: handed, result: result) }
        }
    }

    private func handedOver(build: Int, path: String, result: Result<Void, LocalAgentError>) {
        downloaded = (build, path)
        finish()
        switch result {
        case .success:
            failures = 0
            log("Dictator took build \(build) to verify and install from \(path)")
        case let .failure(error):
            log("Dictator didn't take build \(build): \(error.text)")
            scheduleRetry()
        }
    }

    private func completed() {
        if handingOver { return }
        if let build = downloading { fail(build: build, "the download ended without a file"); return }
        if checking { log("check finished") }
        finish()
    }

    private func fail(build: Int?, _ message: String) {
        disposable.set(nil)
        log("failed\(build.map { " for build \($0)" } ?? ""): \(message)")
        if let build { report(build: build, error: message) }
        finish()
        scheduleRetry()
    }

    private func report(build: Int, error: String) {
        let client = LocalAgentActionService.shared.client
        reportQueue.async { _ = client.reportAppUpdateFailure(build: build, error: error) }
    }

    private func armStall(build: Int) {
        startTimer(&stall, timeout: TeleharnessUpdater.stallTimeout) { [weak self] in
            self?.fail(build: build, "the download made no progress for 2 minutes")
        }
    }

    private func finish() {
        stall?.invalidate()
        stall = nil
        checking = false
        handingOver = false
        downloading = nil
    }

    private func scheduleRetry() {
        let delays = TeleharnessUpdater.retryDelays
        let delay = delays[min(failures, delays.count - 1)]
        failures += 1
        log("trying again in \(Int(delay)) s")
        let attempt = failures
        startTimer(&retry, timeout: delay) { [weak self] in
            self?.retry = nil
            self?.check(reason: "retry \(attempt)")
        }
    }
}

#if DEBUG
private let aiAssistantSelfTest = MetaDisposable()

private func runAIAssistantSelfTest(context: AccountContext) {
    let environment = ProcessInfo.processInfo.environment
    let text = environment["AI_ASSISTANT_SEND"]
    let voicePath = environment["AI_ASSISTANT_SEND_VOICE"]
    if environment["AI_ASSISTANT_OPEN"] != nil {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak context] in
            guard let context else {
                return
            }
            openAIAssistantChat(context)
            guard environment["AI_ASSISTANT_SIDEBAR"] != nil else {
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                func chatsButton(in view: NSView) -> (any NSAccessibilityProtocol)? {
                    guard !view.isHiddenOrHasHiddenAncestor else { return nil }
                    if view is LoomView, view.identifier?.rawValue == "chat.screen" {
                        return view.accessibilityChildren()?.compactMap { $0 as? any NSAccessibilityProtocol }.first {
                            $0.accessibilityLabel() == "Chats"
                        }
                    }
                    return view.subviews.lazy.compactMap(chatsButton).first
                }
                _ = context.window.contentView.flatMap(chatsButton)?.accessibilityPerformPress()
            }
        }
    }
    guard text != nil || voicePath != nil else {
        return
    }
    aiAssistantSelfTest.set((AIAssistantService.shared.connection |> filter { $0.isOnline } |> take(1) |> deliverOnMainQueue).start(next: { [weak context] _ in
        guard let context else {
            return
        }
        if environment["AI_ASSISTANT_NEW_CHAT"] != nil {
            AIAssistantChats.shared(context: context).newChat()
        } else {
            openAIAssistantChat(context)
        }
        let contents = AIAssistantChatContents.shared(context: context)
        var messages: [EnqueueMessage] = []
        if let voicePath, let data = try? Data(contentsOf: URL(fileURLWithPath: voicePath)) {
            let resource = LocalFileMediaResource(fileId: Int64.random(in: 1 ... Int64.max))
            context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data, synchronous: true)
            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: resource.fileId), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: Int64(data.count), attributes: [.Audio(isVoice: true, duration: 3, title: nil, performer: nil, waveform: nil)], alternativeRepresentations: [])
            messages.append(.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []))
        }
        if let text {
            messages.append(.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []))
        }
        _ = contents.enqueueMessages(messages: messages).start()
    }))
}
#endif

private var aiAssistantCallObservers: [String: Disposable] = [:]
private var aiAssistantSpeakerObservers: [String: Disposable] = [:]
private var aiAssistantGroupCallKey: String?
private weak var aiAssistantGroupCall: GroupCallContext?
private var aiAssistantGroupCallTitle: String?

private func postAIAssistantCallEnded(account: Int64, peerId: EnginePeer.Id?, title: String, payload: [String: Any]) {
    guard let peerId, AIAssistantService.shared.hasAppHooks else {
        return
    }
    let chat = peerId.toInt64()
    let kind = peerId.namespace == Namespaces.Peer.CloudUser ? "private" : "group"
    guard !AIAssistantService.shared.appHooks(.callEnded, chat: chat, kind: kind, account: account).isEmpty else {
        return
    }
    AIAssistantService.shared.postAppHookEvent(.callEnded, chat: chat, kind: kind, title: title, messages: [payload], account: account)
}

func observeAIAssistantCall(_ session: PCallSession) {
    let key = "call-\(ObjectIdentifier(session).hashValue)"
    guard aiAssistantCallObservers[key] == nil else {
        return
    }
    let accountId = session.account.id
    let accountPeerId = session.account.peerId.toInt64()
    let peerId = session.peerId
    let isOutgoing = session.isOutgoing
    var activeSince: Date?
    aiAssistantCallObservers[key] = (session.state |> deliverOnMainQueue).start(next: { [weak session] state in
        if case .active = state.state, activeSince == nil {
            activeSince = Date()
        }
        if case .terminated = state.state {
            let minutes = activeSince.map { Int((Date().timeIntervalSince($0) / 60).rounded()) } ?? 0
            postAIAssistantCallEnded(account: accountPeerId, peerId: peerId, title: session?.peer?.displayTitle ?? L.localAgent.hooksInstallContact, payload: ["minutes": minutes, "outgoing": isOutgoing, "answered": activeSince != nil])
        }
        switch state.state {
        case .active:
            if let context = appDelegate?.accountContext(for: accountId) {
                AIAssistantCallListener.callBecameActive(context: context, key: key, title: session?.peer?.displayTitle ?? L.localAgent.hooksInstallContact, isGroup: false)
            }
            AIAssistantCallListener.setMicEnabled(!state.isMuted, key: key)
        case .terminated:
            AIAssistantCallListener.callEnded(key: key)
            aiAssistantCallObservers.removeValue(forKey: key)?.dispose()
        default:
            break
        }
    })
}

private final class AIAssistantSpeakerFeed {
    private let key: String
    private let selfName: String
    private var tracker = AIAssistantDominantSpeaker()
    private var timer: SwiftSignalKit.Timer?
    private var shown: String?
    var names: [EnginePeer.Id: String] = [:]
    var me: EnginePeer.Id?
    var levels: [EnginePeer.Id: Float] = [:]
    var mine: Float = 0
    var muted = true

    init(key: String, selfName: String) {
        self.key = key
        self.selfName = selfName
    }

    func start() {
        let timer = SwiftSignalKit.Timer(timeout: 0.1, repeat: true, completion: { [weak self] in
            self?.tick()
        }, queue: .mainQueue())
        self.timer = timer
        timer.start()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        var input: [String: Double] = [:]
        for (peerId, level) in levels where peerId != me {
            if let name = names[peerId] {
                input[name] = max(input[name] ?? 0, Double(level))
            }
        }
        if !muted {
            input[selfName] = Double(mine)
        }
        let current = tracker.update(input, at: CACurrentMediaTime())
        guard current != shown else {
            return
        }
        shown = current
        AIAssistantCallListener.setSpeakers(current.map { [$0] } ?? [], key: key)
    }
}

private func cleanupGroupCall(key: String) {
    AIAssistantCallListener.callEnded(key: key)
    aiAssistantCallObservers.removeValue(forKey: key)?.dispose()
    aiAssistantSpeakerObservers.removeValue(forKey: key)?.dispose()
    if aiAssistantGroupCallKey == key { aiAssistantGroupCallKey = nil }
}

func observeAIAssistantGroupCall(_ value: GroupCallContext?) {
    let key = value.map { "group-\(ObjectIdentifier($0.call as AnyObject).hashValue)" }
    if let previous = aiAssistantGroupCallKey, previous != key {
        cleanupGroupCall(key: previous)
    }
    guard let value, let key, aiAssistantCallObservers[key] == nil else { return }
    aiAssistantGroupCallKey = key
    aiAssistantGroupCall = value
    aiAssistantGroupCallTitle = nil
    let call = value.call
    let context = call.accountContext
    let peerTitle = call.peer?.displayTitle
    let selfName = L.localAgent.hooksInstallYou
    let feed = AIAssistantSpeakerFeed(key: key, selfName: selfName)
    let speakers = DisposableSet()
    var lastPeerIds: [String: EnginePeer.Id]?
    speakers.add((combineLatest(call.members, call.joinAsPeerIdValue) |> deliverOnMainQueue).start(next: { members, me in
        var names: [EnginePeer.Id: String] = [:]
        var peers: [String: EngineRawPeer] = [:]
        for participant in members?.participants ?? [] {
            guard let peer = participant.peer else { continue }
            let raw = peer._asPeer()
            let label = peer.id == me ? selfName : raw.displayTitle
            names[peer.id] = label
            peers[label] = raw
        }
        feed.names = names
        feed.me = me
        let ids = peers.mapValues(\.id)
        if lastPeerIds != ids {
            lastPeerIds = ids
            AIAssistantCallListener.setSpeakerPeers(peers, key: key)
        }
    }))
    speakers.add((call.audioLevels |> deliverOnMainQueue).start(next: { levels in
        var result: [EnginePeer.Id: Float] = [:]
        for (peerId, _, level, hasVoice) in levels where hasVoice {
            result[peerId] = max(result[peerId] ?? 0, level)
        }
        feed.levels = result
    }))
    speakers.add((call.myAudioLevel |> deliverOnMainQueue).start(next: { feed.mine = $0 }))
    speakers.add((call.isMuted |> deliverOnMainQueue).start(next: { feed.muted = $0 }))
    speakers.add(ActionDisposable { Queue.mainQueue().async { feed.stop() } })
    feed.start()
    aiAssistantSpeakerObservers[key] = speakers
    let joined = Date()
    let groupPeerId = call.peer?.id
    aiAssistantCallObservers[key] = (combineLatest(call.state, call.isMuted, call.canBeRemoved) |> deliverOnMainQueue).start(next: { state, isMuted, canBeRemoved in
        if canBeRemoved {
            postAIAssistantCallEnded(account: context.peerId.toInt64(), peerId: groupPeerId, title: aiAssistantGroupCallTitle ?? peerTitle ?? L.localAgent.hooksInstallGroupCallFallback, payload: ["minutes": Int((Date().timeIntervalSince(joined) / 60).rounded()), "group": true])
            cleanupGroupCall(key: key)
            return
        }
        aiAssistantGroupCallTitle = state.title ?? peerTitle
        if case .connected = state.networkState {
            AIAssistantCallListener.callBecameActive(context: context, key: key, title: state.title ?? peerTitle ?? L.localAgent.hooksInstallGroupCall, isGroup: true)
        }
        AIAssistantCallListener.setMicEnabled(!isMuted, key: key)
    })
}

private func aiAssistantGroupCallTarget(_ context: any AccountContextProtocol, _ window: PlatformWindow, _ _: NSPoint) -> AIFloatingWindowTarget? {
    guard let value = aiAssistantGroupCall, let key = aiAssistantGroupCallKey, value.window.window === window, value.call.accountContext.peerId == context.peerId, let content = window.contentHost else {
        return nil
    }
    let title = aiAssistantGroupCallTitle ?? value.call.peer?.displayTitle ?? L.localAgent.hooksInstallGroupCall
    let rect = content.rect(content.bounds, toHost: nil).insetBy(dx: 10, dy: 10)
    let conversationKey = value.call.callId.map { "group-call-\($0)" }
    return AIFloatingWindowTarget(key: key, peer: value.call.peer, title: title, place: L.localAgent.hooksInstallGroupCall, rect: rect, view: content, cornerRadius: 20, conversationKey: conversationKey, attach: { contents in
        AIAssistantLiveTranscript.start(key: key, title: title, isGroup: true, contents: contents)
        contents.quoteAttachment(kind: L.localAgent.hooksInstallGroupCall, title: title)
    })
}

private func aiAssistantMiniAppContext(_ app: MiniAppAgentInfo) -> String {
    let address = LocalAgentMiniApp.displayURL(app.url)
    switch app.kind {
    case "instant_view":
        return "[The user attached you to the Instant View page “\(app.title)” (\(address)) open in Telegram's browser, app \(app.id) in mini_apps. Questions are about this page unless they clearly are not. Read its text with mini_app_read (app \(app.id)) before answering: summaries, explanations, translations and questions about it come from that text. The page is shown natively and has nothing to click.]"
    case "website":
        return "[The user attached you to the web page “\(app.title)” (\(address)) open in Telegram's browser, app \(app.id) in mini_apps. Requests are about this page unless they clearly are not. Look at it with mini_app_read (app \(app.id)) first, then act on it with mini_app_click, mini_app_type and mini_app_scroll. Anything that pays, sends or confirms asks the user first.]"
    default:
        let bot = app.bot.map { " of @\($0)" } ?? ""
        return "[The user attached you to the mini app “\(app.title)”\(bot) open in Telegram, app \(app.id) in mini_apps. Requests are about it unless they clearly are not. Look at it with mini_app_read (app \(app.id)) first, then act inside it with mini_app_click, mini_app_type, mini_app_scroll and mini_app_button. Anything that pays, sends or confirms asks the user first.]"
    }
}

private func aiAssistantMiniAppTarget(_ _: any AccountContextProtocol, _ window: PlatformWindow, _ point: NSPoint) -> AIFloatingWindowTarget? {
    guard let window = window as? NSWindow, let shown = MiniAppAgentBridge.shown(in: window), let view = (shown.host as? LoomHost)?.appKitView else {
        return nil
    }
    let rect = view.convert(view.bounds, to: nil)
    guard rect.contains(point) else {
        return nil
    }
    let app = shown.info
    let id = app.id
    let key = "app-\(id)"
    let place: String
    let bot: String?
    switch app.kind {
    case "instant_view": (place, bot) = (L.localAgent.hooksInstallInstantView, nil)
    case "website": (place, bot) = (L.localAgent.hooksInstallWebPage, nil)
    default: (place, bot) = (L.localAgent.hooksInstallMiniApp, app.bot)
    }
    let kind = bot.map { L.localAgent.hooksInstallMiniAppBot($0) } ?? place
    return AIFloatingWindowTarget(key: key, peer: nil, title: app.title, place: place, rect: rect.insetBy(dx: 6, dy: 6), view: view, cornerRadius: 12, attach: { contents in
        contents.attachment = AIAssistantAttachment(key: key, title: app.title, context: {
            return MiniAppAgentBridge.list().first(where: { $0.id == id }).map(aiAssistantMiniAppContext)
        }, commands: [
            AIAssistantAttachment.Command(text: "detach", description: L.localAgent.hooksInstallDetachPage, run: { [weak contents] in
                contents?.detach(key: key, note: L.localAgent.hooksInstallDetached(app.title))
            })
        ])
        contents.quoteAttachment(kind: kind, title: app.title)
    })
}

private var modalCoverage: (controller: Weak<AnyObject>, full: Bool, checked: CFTimeInterval)?
private var aiAssistantModalDecision: String?

private func aiAssistantModalNote(_ decision: String) {
    guard decision != aiAssistantModalDecision else {
        return
    }
    aiAssistantModalDecision = decision
    Logger.shared.log("AIAssistant", "modal drop: \(decision)")
}

private func aiAssistantModalScreen(_ controller: ModalPresentable) -> [String] {
    var screen = [String(reflecting: type(of: controller))]
    if let modal = controller as? LoomNavigationHost {
        screen.append(String(reflecting: type(of: modal.controller)))
    }
    return screen
}

private func aiAssistantModalIsFullyAccessible(_ controller: ModalPresentable) -> Bool {
    if let cached = modalCoverage, cached.controller.value === controller, CACurrentMediaTime() - cached.checked < 2 {
        return cached.full
    }
    let gap = LocalAgentUIControl.coverageGap(controller.view, screen: aiAssistantModalScreen(controller))
    let full = gap == nil
    if let gap, modalCoverage?.controller.value !== controller {
        Logger.shared.log("AIAssistant", "\(type(of: controller)) is not a drop target: \(gap)")
    }
    modalCoverage = (Weak(controller), full, CACurrentMediaTime())
    return full
}

private func aiAssistantModalTitle(_ controller: ModalPresentable) -> String {
    let screen = controller.agentScreen
    for candidate in [screen.title, controller.modalHeader?.center?.title] {
        if let title = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { return title }
    }
    let kind = screen.kind.replacingOccurrences(of: "_", with: " ")
    return kind.isEmpty ? L.localAgent.hooksInstallTelegramWindow : kind.prefix(1).uppercased() + kind.dropFirst()
}

private func aiAssistantModalContext(title: String, kind: String, isTop: Bool) -> String {
    let placement = isTop ? "It is the window on top, so ui_snapshot with scope dialog shows just it." : "Another window is open over it now; ui_snapshot shows the window on top, so ask the user to close that one first if the request is about “\(title)”."
    return "[The user attached you to the “\(title)” window (\(kind)) open in Telegram. Requests are about this window unless they clearly are not. \(placement) Look at it with ui_snapshot first, then act in it with ui_press, ui_set_value, ui_scroll and ui_action using ids from the latest snapshot, and prefer a dedicated action when one exists. Anything that sends, pays, deletes or confirms asks the user first.]"
}

private func aiAssistantModalTarget(_ _: any AccountContextProtocol, _ window: PlatformWindow, _ point: NSPoint) -> AIFloatingWindowTarget? {
    guard let window = window as? Window, !AIFloatingAssistant.isLocked else {
        return nil
    }
    let modals = LoomModals.controllers(in: window)
    guard let controller = modals.last else {
        aiAssistantModalNote("no modal in \(type(of: window))")
        return nil
    }
    let view = controller.view
    guard view.window === window, !view.isHiddenOrHasHiddenAncestor else {
        aiAssistantModalNote("\(type(of: controller)) view is in \(view.window.map { String(describing: type(of: $0)) } ?? "no window"), hidden \(view.isHiddenOrHasHiddenAncestor)")
        return nil
    }
    let surface = controller.modal?.containerView.window === window ? controller.modal?.containerView ?? view : view
    let rect = surface.convert(surface.bounds, to: nil)
    guard rect.contains(point) else {
        aiAssistantModalNote("\(type(of: controller)) at \(rect) misses \(point)")
        return nil
    }
    guard aiAssistantModalIsFullyAccessible(controller) else {
        return nil
    }
    aiAssistantModalNote("\(type(of: controller)) is a drop target")
    let title = aiAssistantModalTitle(controller)
    let kind = controller.agentScreen.kind
    let key = "modal-\(kind)"
    let cornerRadius = surface.layer?.cornerRadius ?? view.layer?.cornerRadius ?? 10
    return AIFloatingWindowTarget(key: key, peer: nil, title: title, place: L.localAgent.hooksInstallWindow, rect: rect, view: surface, cornerRadius: max(cornerRadius, 10), attach: { [weak controller, weak window] contents in
        contents.attachment = AIAssistantAttachment(key: key, title: title, context: { [weak controller, weak window] in
            guard let controller, let window, LoomModals.controllers(in: window).contains(where: { $0 === controller }), controller.view.window === window else {
                return nil
            }
            return aiAssistantModalContext(title: title, kind: kind, isTop: LoomModals.controllers(in: window).last === controller)
        }, commands: [
            AIAssistantAttachment.Command(text: "detach", description: L.localAgent.hooksInstallDetachWindow, run: { [weak contents] in
                contents?.detach(key: key, note: L.localAgent.hooksInstallDetached(title))
            })
        ])
        if controller != nil {
            contents.quoteAttachment(kind: L.localAgent.hooksInstallWindow, title: title)
        }
    })
}

func installAIAssistantHooks() {
    let service = AIAssistantService.shared
    DictatorReleaseLink.open = { context, link in
        (context as? AccountContext)?.openLink(link, focuses: true)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { _ = LocalAgentLanguages.keyboardLanguages() }
    AIAssistantChats.pickEmoji = { context, view, select in
        guard let context = context as? AccountContext, let control = view as? LoomPresentationHost else { return }
        let close: () -> Void = { [weak control] in
            if let window = control?.window as? Window { LoomPopovers.closeAll(in: window) }
        }
        guard let picker = AppEmojiPicker(context, mode: .emoji, sendEmoji: { emoji, _ in
            select(emoji, nil)
            close()
        }, sendAnimatedEmoji: { sticker, _, _, _, _ in
            let file = sticker.file._parse()
            select(file.customEmojiText ?? file.stickerText ?? "⭐️", file.fileId.id)
            close()
        }) else { return }
        let retained = picker.chatInteraction
        let prev = picker.interactions.sendAnimatedEmoji
        picker.interactions.sendAnimatedEmoji = { prev($0, $1, $2, $3, $4); _ = retained }
        LoomPopovers.show(picker.controller, for: control, edge: .maxY, inset: NSMakePoint(-110, -30))
    }
    AIFloatingAssistant.navigationChanges = { context in
        (context as? AccountContext)?.bindings.rootNavigation().controllerChanges ?? .complete()
    }
    AIFloatingAssistant.currentChat = { context in
        guard let context = context as? AccountContext else { return nil }
        let controller = context.bindings.rootNavigation().controller
        if let chat = ChatController.binding(controller), chat.mode.customChatContents == nil, let peer = chat.chatInteraction.peer {
            return (peer, peer.displayTitle, L.localAgent.hooksInstallChat)
        }
        if let info = PeerInfoSession.binding(controller) {
            return (info.peer, info.peer.displayTitle, L.localAgent.hooksInstallProfile)
        }
        return nil
    }
    AIAssistantChatContents.focusMessage = { context, messageId in
        guard let context = context as? AccountContext else { return }
        context.focusChatMessage(messageId) { $0.customChatContents == nil }
    }
    AIFloatingAssistant.windowTargets = [aiAssistantGroupCallTarget, aiAssistantMiniAppTarget, aiAssistantModalTarget]
    AssistantContextResolver.windowProviders = [{ window, point in
        guard let context = appDelegate?.activeContext(for: nil), context.window === window, !AIFloatingAssistant.isLocked else { return nil }
        let controller = context.bindings.rootNavigation().controller
        if ChatController.binding(controller) == nil, let loomScreen = controller as? LoomScreenController, let target = loomScreen.assistantContextTarget(atWindowPoint: point) { return target }
        guard let chat = ChatController.binding(controller), chat.mode.customChatContents == nil, let peer = chat.chatInteraction.peer else { return nil }
        let view = controller.view
        guard view.window === window, view.bounds.contains(view.convert(point, from: nil)) else { return nil }
        let peerID = peer.id.toInt64()
        let title = peer.displayTitle
        return AssistantDropTarget(
            id: "telegram-chat:\(peerID)", zone: .chat, chipLabel: title, title: title,
            symbol: AssistantContextZone.chat.defaultSymbol, highlightRectInWindow: view.convert(view.bounds, to: nil),
            cornerRadius: 10, view: view, window: window, conversationKey: "chat-\(peerID)",
            metadata: ["peerId": "\(peerID)", "title": title],
            contextSummary: { "[Attached Telegram chat]\nChat: \(title) (peer id \(peerID))" }
        )
    }]
    AIFloatingAssistant.selectedMessages = { context in
        guard let context = context as? AccountContext, let chat = ChatController.binding(context.bindings.rootNavigation().controller), chat.mode.customChatContents == nil, let peer = chat.chatInteraction.peer, let selected = chat.chatInteraction.presentation.selectionState?.selectedIds, !selected.isEmpty else { return nil }
        return (peer, selected.sorted(), { [weak chat] in chat?.chatInteraction.update { $0.withoutSelectionState() } })
    }
    AIFloatingAssistant.messageTarget = { context, point in
        guard let context = context as? AccountContext, let chat = ChatController.binding(context.bindings.rootNavigation().controller), let peer = chat.chatInteraction.peer, let target = chat.floatingMessageTarget(atWindowPoint: point) else { return nil }
        return AIFloatingMessageTarget(message: target.message._asMessage(), rect: target.rect, view: target.view, overlay: target.view.window?.contentView, cornerRadius: target.cornerRadius, bubble: target.bubble, quote: AIFloatingMessageTarget.quote(target.message._asMessage(), chat: peer))
    }
    AIFloatingAssistant.peerDropTarget = { window, point in
        if let target = ChatListDropTarget.resolve(in: window, atWindowPoint: point) {
            switch target.item {
            case let .peer(peer): return AIFloatingPeerDropMatch(item: .peer(peer), rect: target.rect, cornerRadius: target.cornerRadius)
            case let .message(message, chat): return AIFloatingPeerDropMatch(item: .message(message, chat: chat), rect: target.rect, cornerRadius: target.cornerRadius)
            }
        }
        if let target = NewsHomeFeeds.dropTarget(in: window, atWindowPoint: point) {
            return AIFloatingPeerDropMatch(item: .message(target.message, chat: target.chat), rect: target.rect, cornerRadius: 10)
        }
        return nil
    }
    AIAssistantChats.open = { openAIAssistantChat($0.concrete, contents: $1, animated: $2, draft: $3) }
    AIAssistantChats.notify = { context, conversation, title, body in
        guard UNUserNotifications.current != nil, ApiEnvironment.legacyContainerURL?.path != nil else { return }
        let isLocked = appDelegate?.lock?.state.isLocked ?? true
        UNUserNotifications.current?.add(PlatformNotificationRequest(identifier: "ai-assistant-\(context.account.id.int64)-\(conversation)", title: isLocked ? appName : title,
                                                                     body: isLocked ? L.notification.lockedPreview : body, soundName: PlatformNotificationRequest.defaultSoundName,
                                                                     userInfo: ["accountId": context.account.id.int64, "ai.conversation": Int(conversation)]))
    }
    AIAssistantChats.installProject = { context, files in
        guard let context = context as? AccountContext else { return }
        TelegramLoomPlugins.installBubble(files, context: context)
    }
    AIAssistantChats.updateSidebar = { _, animated in
        appDelegate?.enumerateApplicationContexts { $0.panes.updateTrailing(animated: animated) }
    }
    func whenAssistantEnabled<T, R: Equatable>(_ context: any AccountContextProtocol, _ source: @escaping (AIAssistantChats) -> Signal<T, NoError>, empty: R, transform: @escaping (T) -> R) -> Signal<R, NoError> {
        (Signal<Void, NoError>.single(()) |> deliverOnMainQueue) |> mapToSignal { _ in
            combineLatest(service.enabled |> distinctUntilChanged, source(AIAssistantChats.shared(context: context)))
        } |> map { $0 ? transform($1) : empty } |> distinctUntilChanged
    }
    AppActions.register(.chatListAIAssistant) { context, _ in
        whenAssistantEnabled(context, \.unreadPeersSignal, empty: nil) {
            ChatListAIAssistantItem(peer: EnginePeer(AIAssistantChatContents.peer), preview: "", timestamp: 0, isOnline: false, unreadPeers: Set($0.map(EnginePeer.Id.init)), showsRow: false)
        }
    }
    AppActions.register(.chatListOpenAIAssistant) { openAIAssistantChat($0.concrete, animated: $1) }
    AppActions.register(.chatListAIAssistantMenuItems) { context, _ in
        [
            ContextMenuItem(L.localAgent.hooksInstallAssistantSettings, handler: { AIAssistantLoomScreens.openSettings(context) }, itemImage: MenuAnimation.menu_gear.rawValue),
            ContextMenuItem(L.localAgent.hooksInstallClearHistory, handler: { AIAssistantChatContents.shared(context: context).clearHistory() }, itemImage: MenuAnimation.menu_clear_history.rawValue),
        ]
    }
    ShareAITargets.list = { context in
        whenAssistantEnabled(context, \.shareTargets, empty: []) {
            $0.map { ShareAITarget(id: $0.id, title: $0.title, status: $0.preview, peer: EnginePeer($0.peer), date: $0.timestamp, badge: $0.chatPeer != nil) }
        }
    }
    ShareAITargets.send = { context, id, content, comment in
        let chats = AIAssistantChats.shared(context: context)
        switch content {
        case let .messages(ids): chats.share(messages: ids, to: id, comment: comment)
        case let .text(text): chats.share(text: text, to: id, comment: comment)
        }
    }
    AppActions.register(.chatListAIChats) { context, _ in
        whenAssistantEnabled(context, \.chatListRows, empty: []) {
            $0.map { ChatListAIChatItem(id: $0.id, peer: EnginePeer($0.peer), title: $0.title, preview: $0.preview, timestamp: $0.timestamp, unread: $0.unread, pinned: $0.pinned) }
        }
    }
    AppActions.register(.chatListOpenAIChat) { AIAssistantChats.shared(context: $0).open($1.0, animated: $1.1) }
    AppActions.register(.chatListHideAIChat) { AIAssistantChats.shared(context: $0).setChatList($1, false) }
    AppActions.register(.chatListPinAIChat) { AIAssistantChats.shared(context: $0).setChatListPinned($1.0, $1.1) }
    AppActions.register(.chatListMarkAIChatRead) { AIAssistantChats.shared(context: $0).markRead($1) }
    AppActions.register(.chatListOpenAIChatProfile) { AIAssistantChats.shared(context: $0).openProfile(conversation: $1) }
    AppActions.register(.chatListOpenedAIChat) { context, peerId in
        guard let contents = (context.openChatSession as? ChatPane)?.mode.customChatContents as? AIAssistantChatContents, contents.avatarPeer?.id == peerId else { return nil }
        return contents.conversationId
    }
    AppActions.register(.settingsDictatorStatus) { _, _ in LoomAppDataAIAssistant.settingsStatus }
    AppActions.register(.settingsDictatorOpen) { context, _ in AIAssistantLoomScreens.openDictator(context) }
}

enum LoomAgentScreens {
    static let sources = loomScreenUpdates.sources

    static func screens() -> [String: URL] {
        var listed = loomScreenUpdates.screenSources.filter { !LocalAgentActionDispatcher.isLockedScreen($0.key) }
        for id in sources.moduleIDs where sources.lockReason(of: id) == nil { listed[id] = sources.url(of: id) }
        return listed
    }

    static let tools: LoomAgentTools? = {
        guard let overrides = telegramLoomUI.resolver.directory else { return nil }
        let context = telegramLoomUI.context
        let vocabulary = LoomDocs.HostVocabulary(colors: context.theme.colors.keys.sorted(), fonts: context.theme.fontSizes.keys.sorted(), images: LoomEditorTools.imageNames)
        let host = LoomDirectoryHost(
            bundled: screens, overrides: overrides,
            renderDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("loom-agent-renders", isDirectory: true),
            prelude: LoomPrelude.telegram, vocabulary: vocabulary, context: { telegramLoomUI.refresh() },
            themes: { LoomEditorTools.themes }, strings: { LoomEditorTools.englishStrings },
            signer: telegramLoomUI.resolver.signer, requireSignatures: telegramLoomUI.resolver.requireSignatures,
            grantsAppAccess: telegramLoomUI.resolver.grantsAppAccess, userPrelude: telegramLoomUI.resolver.userPrelude
        )
        host.drafts = (read: { LoomDeveloperWindow.draft(of: $0) }, write: { LoomDeveloperWindow.writeDraft(id: $0, source: $1) })
        LocalAgentActionDispatcher.draftsScreen = { LoomDeveloperWindow.isEditing(screen: $0) }
        let tools = LoomAgentTools(host: host, contracts: Set(LoomSkinContracts.all.keys))
        tools.previewContracts = LoomSkinContracts.probes
        tools.previewSkins = { TelegramSkins.shared.previewSkins }
        #if DEBUG
        tools.recordingView = { id in
            guard !LocalAgentActionDispatcher.isLockedScreen(id), host.changeRefusal(id: id) == nil else { return nil }
            return try DevInspector.recordingView(id)
        }
        #endif
        return tools
    }()

    static let changes: Set<String> = ["loom_task", "loom_ast", "loom_write_screen", "loom_edit_screen", "loom_revert_screen", "loom_undo", "loom_redo", "loom_goto"]

    static func call(_ name: String, _ params: [String: Any]) -> [String: Any] {
        guard LocalAgentCatalog.assistantLoomTools.contains(name) || ["loom_ast", "loom_diff", "loom_query", "loom_budget", "loom_graph", "loom_record_start", "loom_record_stop", "loom_replay", "loom_step", "loom_previews", "loom_contract_test", "loom_task", "loom_tree", "loom_why"].contains(name) else { return ["ok": false, "error": "Use addon_* tools to build a Telegram add-on."] }
        guard let tools else { return ["ok": false, "error": "This Telegram build can't change its own screens."] }
        if name == "loom_current_screen" { return current(tools: tools) }
        let screen = params[name == "loom_task" ? "screen" : "id"] as? String
        if changes.contains(name), let id = screen, LocalAgentActionDispatcher.isLockedScreen(id) {
            return ["ok": false, "error": "\(id) is a locked screen: sign-in, passcode, proxy, recovery, payments and privacy screens can't be changed"]
        }
        if changes.contains(name), name != "loom_revert_screen", let id = screen, LoomScreenResolver.versioning?.screen(id).isEmpty == false {
            return ["ok": false, "error": "Telegram received a newer version of \(id) without its source, so it can't be changed until the next Telegram update."]
        }
        let result = tools.call(name, params)
        if result["version"] != nil, let id = screen { LoomDeveloperWindow.screenApplied(id) }
        return result
    }

    static func perform(_ name: String, _ params: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        let run = { DispatchQueue.main.async { completion(name == "loom_design_review" ? designReview(params) : call(name, params)) } }
        guard !LocalAgentActionDispatcher.loomToolsWithoutSources.contains(name), params["id"] as? String != LoomOverrideHistory.componentsID else { return run() }
        DispatchQueue.main.async {
            loomScreenUpdates.prepareSources { problem in
                guard let problem else { return run() }
                DispatchQueue.main.async { completion(["ok": false, "error": problem]) }
            }
        }
    }

    static let reviewImageBudget = 3 << 20

    static func designReview(_ params: [String: Any]) -> [String: Any] {
        guard let tools else { return ["ok": false, "error": "This Telegram build can't review its own screens."] }
        guard let id = params["id"] as? String, !LocalAgentActionDispatcher.isLockedScreen(id), tools.host.screens().contains(where: { $0.id == id }) else {
            return ["ok": false, "error": "Review a screen that loom_list_screens lists."]
        }
        guard let source = moduleSource(id, tools: tools) else { return ["ok": false, "error": "\(id) has no source in this Telegram build."] }
        let prelude = [tools.host.prelude, tools.host.components()].compactMap { $0 }.joined(separator: "\n")
        let modules = tools.host.moduleContext(for: id, useCurrentSource: true)
        let scenario = LoomDesignReview.scenario(beside: LoomScreenCatalog.bundledScreens().first(where: { $0.id == id })?.url)
        func render(scale: CGFloat) -> (renders: [LoomDesignReview.Render], errors: [String]) {
            LoomDesignReview.render(source: source, prelude: prelude, context: tools.host.context, themes: tools.host.themes,
                                    modules: modules.resolver, sourceID: modules.sourceID, scenario: scenario, scale: scale)
        }
        var rendered = render(scale: 2)
        if rendered.renders.reduce(0, { $0 + $1.png.count }) > reviewImageBudget { rendered = render(scale: 1) }
        var report = LoomDesignReview.report(id: id, source: source, renders: rendered.renders, renderErrors: rendered.errors, mockData: scenario != nil)
        report["images"] = rendered.renders.map { ["theme": $0.theme, "width": $0.width, "base64": $0.png.base64EncodedString()] as [String: Any] }
        return report
    }

    static func current(tools: LoomAgentTools) -> [String: Any] {
        let changeable: (String) -> Bool = { sources.isModule($0) && sources.lockReason(of: $0) == nil }
        guard let context = appDelegate?.activeContext(for: nil), let report = LocalAgentScreenPicker.report(visibleScreens(context, tools: tools), source: { moduleSource($0, tools: tools) }, changeable: changeable) else {
            return ["ok": false, "error": "No Telegram screen that can be changed is open. Ask the user which screen they mean, or pick one with loom_list_screens."]
        }
        return report
    }

    private struct ShownDocument {
        let id: String
        let view: NSView
        let controller: LoomScreenController?
        let chrome, sensitive: Bool
        let title: String
        let overridden: Bool
    }

    private static func shownDocuments(in window: NSWindow) -> [ShownDocument] {
        var shown: [ShownDocument] = []
        for controller in LoomScreenController.visible {
            guard let id = controller.screenId, let view = controller.platformView, view.window === window, !view.isHiddenOrHasHiddenAncestor else { continue }
            var overridden = false
            if case .override = controller.origin { overridden = true }
            shown.append(ShownDocument(id: id, view: view, controller: controller, chrome: controller.document.meta["chrome"]?.isTruthy == true, sensitive: controller.document.meta["sensitive"]?.isTruthy == true, title: controller.titleText ?? controller.defaultBarTitle, overridden: overridden))
        }
        for embedded in LoomEmbeddedScreen.visible where embedded.platformView.window === window {
            guard let id = embedded.source.id, !shown.contains(where: { $0.view === embedded.platformView }) else { continue }
            shown.append(ShownDocument(id: id, view: embedded.platformView, controller: nil, chrome: embedded.document.meta["chrome"]?.isTruthy == true, sensitive: embedded.document.meta["sensitive"]?.isTruthy == true, title: "", overridden: embedded.isOverridden))
        }
        return shown
    }

    private static func pointer(in window: NSWindow) -> NSPoint? {
        let location = Platform.current.input.mouseLocation
        guard NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0) == window.windowNumber else { return nil }
        return window.convertPoint(fromScreen: location)
    }

    static func visibleScreens(_ context: AccountContext, tools: LoomAgentTools) -> [LocalAgentVisibleScreen] {
        var window: NSWindow = context.window
        if let key = NSApp.keyWindow, key !== context.window, shownDocuments(in: key).contains(where: { !$0.chrome }) { window = key }
        let shown = shownDocuments(in: window)
        let modal = (window as? Window).flatMap { LoomModals.controllers(in: $0).last } as? LoomScreenModal
        let top: LoomScreenHost? = window === context.window ? (isEmptyChatPane(context.bindings.rootNavigation().controller) ? context.bindings.mainViewController?.root : nil) ?? context.bindings.rootNavigation().controller : nil
        let responder = window.firstResponder as? NSView
        let point = pointer(in: window)
        let frames = shown.map { $0.view.convert($0.view.bounds, to: nil) }
        func area(_ index: Int) -> CGFloat { frames[index].width * frames[index].height }
        return shown.enumerated().map { index, item in
            let container = shown.indices.filter { $0 != index && shown[$0].view !== item.view && item.view.isDescendant(of: shown[$0].view) }.min { area($0) < area($1) }
            let kind: LocalAgentVisibleScreen.Kind = modal.map { item.controller === $0.screen } == true ? .modal : (item.controller == nil ? .embedded : .screen)
            let locked = LocalAgentActionDispatcher.isLockedScreen(item.id) || item.sensitive || tools.host.changeRefusal(id: item.id) != nil
            let inTopPane = top.map { item.controller === $0 || item.view.isDescendant(of: $0.view) } ?? false
            return LocalAgentVisibleScreen(
                id: item.id, title: item.title, kind: kind, frame: frames[index], locked: locked, overridden: item.overridden,
                chrome: item.chrome, parent: container.map { shown[$0].id },
                focused: responder?.isDescendant(of: item.view) == true, underPointer: point.map { frames[index].contains($0) } ?? false, inTopPane: inTopPane
            )
        }
    }

    private static func moduleSource(_ id: String, tools: LoomAgentTools) -> String? {
        tools.host.source(of: id) ?? sources.source(of: id)?.text
    }
}

enum LoomAgentRedo {
    static func request(_ records: [LoomOverrideRecord]) {
        guard !records.isEmpty, let account = appDelegate?.activeContext(for: nil)?.account else { return }
        let chat = String(account.peerId.toInt64())
        let ids = records.map(\.id)
        let text = prompt(records)
        DispatchQueue.global(qos: .utility).async {
            let client = LocalAgentClient()
            guard client.isAvailable else { return }
            if case .success = client.startTask(title: "Carry interface changes over to updated screens", prompt: text, chat: chat) {
                loomScreenUpdates.versions.noteRedoRequested(ids)
            }
        }
    }

    static func prompt(_ records: [LoomOverrideRecord]) -> String {
        var lines = ["Telegram updated some of its screens, and these interface changes the user made earlier could not be merged onto the new versions automatically. Until each one is redone, Telegram shows its own new screen:"]
        for record in records.prefix(8) {
            let request = record.request.isEmpty ? "no request was recorded; infer it from the old diff or copy" : record.request
            lines.append("- \(record.id): \"\(request)\" (\(record.reason))")
        }
        lines.append("For each one: call loom_pending_changes for the request and the old diff, read the new screen with loom_read_screen, make the same change with as few edits as possible with loom_edit_screen (dry_run first, then install it with the same request), or loom_write_screen with the same request when the screen changed too much for small edits. Change nothing else. If a change can't be redone, call loom_pending_changes with failed set to the screen id and a short reason. Finish with one short, quiet note to the user in their language that says which interface changes were carried over and, for any that failed, that it needs another look and they can ask you to try again. Don't mention Loom.")
        return lines.joined(separator: "\n")
    }
}

func installLoomAgentScreens() {
    let lockedScreens = LoomScreenIDMemo(LocalAgentActionDispatcher.isLockedScreen)
    LoomScreenResolver.lockedScreen = { lockedScreens($0) }
    loomScreenUpdates.installSources()
    LoomDeveloperHooks.screenTool = LoomAgentScreens.perform
    loomScreenUpdates.versions.onPending = LoomAgentRedo.request
    MainSplitLoomLayout.overrides = { telegramLoomUI.resolver }
}
