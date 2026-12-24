import ApiCredentials
import Foundation
import PlatformServices
import FeatureScreensUI
import Postbox
import TelegramUtils
import SwiftSignalKit
import Colors; import FoundationUtils; import ImageDecodeXPC
import TelegramTheme
import LoomUI
#if DEBUG
import LoomTools
#endif
import LoomTelegram
import AppAnalytics
import LockdownDialogs
import LoomCore
import LoomTelegramAPI
import TelegramCoreBackend
import SettingsUI
import FeatureNavigation
import InputDataUI
import TelegramCore
import LocalAnimations
import ChatExportUI
import ChatUI
import ChatModeTypes
import InputTextView
import ChatListUI
import HiddenChats
import TelegramContext
import BusinessUI
import WalletUI
import StarsUI
import StatisticsUI
import StoriesUI
import PremiumUI
import PeerModerationUI

let telegramLoomLibraries: LoomLibraries = {
    let libraries = LoomTelegramLibraries.registry()
    #if DEBUG
    libraries.stubs = { LoomLiveStubs.shared?.libraries }
    #endif
    LoomAppMenuHooks.customPresenter = { menu, options in
        guard let event = options.event, let anchor = options.anchor else { return false }
        return StoryVolumeLoomMenu.present(menu, event: event, for: anchor, media: loomMenuMedia)
            || StoryViewerLoomMenus.present(menu, event: event, for: anchor, media: loomMenuMedia)
    }
    let account = LoomAppDataInstall.account
    func window(_ call: LoomCall) -> HandlerWindow? {
        LoomAppDataInstall.window(call) as? HandlerWindow ?? Platform.current.application.openWindows.lazy.compactMap { $0 as? StageWindow }.first(where: \.isMainWindow)
    }
    func renderImage(_ args: [Value], _ call: LoomCall, _ receive: @escaping (CGImage?) -> Void) -> () -> Void {
        guard args.count >= 3, let images = account(call)?.loomImages, let name = args[0].asString, images.handles(name),
              let width = args[1].asDouble, let height = args[2].asDouble, (1...4096).contains(width), (1...4096).contains(height) else {
            receive(nil)
            return {}
        }
        var pending: (LoomImageSource, LoomImageRequest?)?
        var finished = false
        let request = images.loadImage(name, size: CGSize(width: width, height: height), scale: 1) { image, final in
            guard !finished, image != nil || final else { return }
            finished = true
            pending = nil
            receive(image)
        }
        if !finished { pending = (images, request) }
        return {
            pending?.1?.cancel()
            pending = nil
        }
    }
    func writePNG(_ image: CGImage) -> URL? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("loom-image-\(UUID().uuidString).png")
        guard let data = Platform.current.pngData(image),
              (try? data.write(to: file, options: .atomic)) != nil else { return nil }
        return file
    }
    func page(_ args: [Value], _ call: LoomCall) -> (LoomScreenController, String, [String: Value])? {
        guard let view = call.origin as? PlatformHost, let screen = LoomScreenController.owner(of: view), let id = args.first?.text, !id.isEmpty else { return nil }
        if args.count > 1, case let .record(record) = args[1] { return (screen, id, record.dictionary) }
        return (screen, id, [:])
    }
    func runConfirm(_ call: LoomCall, _ window: PlatformWindow, _ args: [Value], offset: Int, onSuccess: @escaping () -> Void, onCancel: (() -> Void)? = nil) {
        let destructive = args.count > offset + 3 && args[offset + 3].isTruthy
        let cancel = args.count > offset + 4 && !args[offset + 4].text.isEmpty ? args[offset + 4].text : L.alert.cancel
        let ok = args.count > offset + 2 && !args[offset + 2].text.isEmpty ? args[offset + 2].text : L.alert.ok
        LoomAppUI.ask(args[offset + 1].text, title: args[offset] == .null ? appName : args[offset].text, ok: ok, cancel: cancel, destructive: destructive, fullHeader: call.ownerScreen?.meta["confirmLayout"] == "fullHeader", for: window) { answer in
            if answer.ok { onSuccess() } else { onCancel?() }
        }
    }
    func runChoose(_ call: LoomCall, _ window: PlatformWindow, _ args: [Value], offset: Int, onSuccess: @escaping (Int) -> Void, onCancel: (() -> Void)? = nil) {
        let option = args[offset + 1].text.isEmpty ? nil : args[offset + 1].text
        let header = args.count > offset + 2 && !args[offset + 2].text.isEmpty ? args[offset + 2].text : appName
        let button = args.count > offset + 3 && !args[offset + 3].text.isEmpty ? args[offset + 3].text : L.alert.ok
        LoomAppUI.ask(args[offset].text, title: header, ok: button, third: option, fullHeader: call.ownerScreen?.meta["confirmLayout"] == "fullHeader", for: window) { answer in
            if answer.ok { onSuccess(answer.third ? 1 : 0) } else { onCancel?() }
        }
    }
    func accountAction(_ name: String, _ body: @escaping (AccountContext, [Value], LoomCall) -> Void) {
        libraries.implementAction(name) { args, call in if let context = account(call) { body(context, args, call) } }
    }
    func windowAction(_ name: String, _ body: @escaping (HandlerWindow, [Value], LoomCall) -> Void) {
        libraries.implementAction(name) { args, call in if let window = window(call) { body(window, args, call) } }
    }
    func accountSource(_ name: String, _ body: @escaping (AccountContext, [Value], LoomCall, @escaping (Value) -> Void) -> () -> Void) {
        libraries.implementSource(name) { args, call, update in account(call).map { body($0, args, call, update) } ?? {} }
    }

    windowAction("ui.confirm") { window, args, call in runConfirm(call, window, args, offset: 1, onSuccess: { call.send(args[0].text, []) }) }
    libraries.implementAsync("ui.confirm") { args, call in
        guard let window = window(call), args.count >= 2 else { call.reply(.bool(false)); return }
        runConfirm(call, window, args, offset: 0, onSuccess: { call.reply(.bool(true)) }, onCancel: { call.reply(.bool(false)) })
    }
    windowAction("ui.confirmTable") { window, args, call in
        guard args.count == 6 else { return }
        let rows = (args[5].asList ?? []).compactMap { row -> ModalAlertData.TableRow? in
            guard case let .record(fields) = row else { return nil }
            let icon: ModalAlertData.TableRow.Icon?
            switch fields["currency"]?.asString {
            case "TON": icon = .init(key: "TON", image: TelegramThemeHooks.shared.image(.iconTonCurrency).precomposed(), accessibilityLabel: "TON")
            case "XTR": icon = .init(key: "XTR", image: TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(), accessibilityLabel: L.voiceOver.commonStars)
            default: icon = nil
            }
            return .init(title: fields["label"]?.text ?? "", value: fields["value"]?.text ?? "", valueLineLimit: 1, icon: icon)
        }
        let data = ModalAlertData(title: args[1].text, info: args[2].text, description: nil, ok: args[3].text, options: [], mode: .confirm(text: args[4].text, isThird: false), footer: ModalAlertData.Footer.table(id: "footer", rows: rows))
        showModalAlert(for: window, data: data, completion: { _ in call.send(args[0].text, []) })
    }
    windowAction("ui.choose") { window, args, call in runChoose(call, window, args, offset: 1, onSuccess: { call.send(args[0].text, [.int($0)]) }) }
    libraries.implementAsync("ui.choose") { args, call in
        guard let window = window(call), args.count >= 2 else { call.reply(.null); return }
        runChoose(call, window, args, offset: 0, onSuccess: { call.reply(.int($0)) }, onCancel: { call.reply(.null) })
    }
    libraries.implementAsync("ui.confirmOption") { args, call in
        guard let window = window(call), args.count >= 3 else { call.reply(.null); return }
        let spec: [String: Value] = ["title": args.count > 3 ? args[3] : .null, "text": args[0], "ok": args[1], "option": args[2], "checked": .bool(args.count > 4 && args[4].isTruthy)]
        LoomAsk.present(for: window, spec: .record(LoomRecord(spec)), appName: appName, images: nil) { answer in
            guard case let .record(fields) = answer, fields["ok"]?.isTruthy == true else { call.reply(.null); return }
            call.reply(fields["checked"] ?? .bool(false))
        }
    }
    libraries.implementAsync("ui.ask") { args, call in
        guard let window = window(call), let spec = args.first else { call.reply(LoomAsk.answer(button: "cancel", checked: false)); return }
        call.waiveTimeout()
        let origin = call.origin as? LoomView
        let screen = origin.flatMap(LoomScreenController.owner(of:))
        let host = LoomAskHost(owner: screen ?? origin, images: screen?.images, layers: screen?.layers, account: screen?.account,
                               trust: screen?.trust ?? origin?.trust ?? .untrusted, send: { call.send($0, $1) })
        LoomAsk.present(for: window, spec: spec, appName: appName, images: screen?.images, host: host) { call.reply($0) }
    }
    libraries.implementAction("ui.askUpdate") { args, call in
        guard let spec = args.first, let origin = call.origin as? LoomView else { return }
        LoomAsk.update(owner: LoomScreenController.owner(of: origin) ?? origin, spec: spec)
    }
    libraries.implementAction("ui.tooltip") { args, call in
        guard args.count >= 2, let view = call.origin as? LoomView else { return }
        let options = args.count > 2 ? args[2] : .null
        if let anchor = view.popoverAnchor(id: args[0].text) {
            LoomTooltipCall.show(at: .init(view: anchor, rect: anchor.bounds), text: args[1].text, options: options, call: call)
        } else if let asked = LoomAsk.anchor(args[0].text, owner: LoomScreenController.owner(of: view) ?? view) {
            LoomTooltipCall.show(at: .init(view: asked.view, rect: asked.rect), text: args[1].text, options: options, call: call)
        }
    }
    libraries.implementAction("ui.confirmOption") { args, call in
        guard let window = window(call), args.count >= 4 else { return }
        let header = args.count > 4 && args[4] != .null ? args[4].text : appName
        LoomAppUI.ask(args[1].text, title: header, ok: args[2].text, option: args[3].text, checked: args.count > 5 && args[5].isTruthy, for: window) { answer in
            if answer.ok { call.send(args[0].text, [.bool(answer.checked)]) }
        }
    }
    libraries.implementAction("ui.modal") { args, call in
        guard args.count >= 3, let (screen, id, state) = page(args, call), let context = account(call), let window = window(call) else { return }
        guard let modal = LoomScreens.modal(id, context: context, state: state, trust: screen.trust, onResult: { result in
            DispatchQueue.main.async { call.send(args[2].text, [result]) }
        }) else { return }
        if modal.screen.images == nil { modal.screen.images = screen.images }
        var options: LoomRecord = [:]
        if args.count > 3, case let .record(record) = args[3] { options = record }
        if let names = options["stickers"]?.asList {
            for name in names.prefix(100) {
                if let file = screen.stickerFiles.file(name.text) { modal.screen.stickerFiles.register(file) }
            }
        }
        let origin = call.origin as? LoomView
        let source = options["source"]?.asString.flatMap { id in origin.map { LoomModalSource.element(id, in: $0) } } ?? .automatic
        LoomScreens.present(modal, for: window, style: options["style"]?.asString.flatMap(LoomModalStyle.init(name:)) ?? .sheet, source: source)
    }
    libraries.implementAction("ui.forward") { args, call in
        guard args.count == 3, let (screen, id, state) = page(args, call), let context = account(call), let window = window(call) else { return }
        let result = screen.onResult
        let tag = args[2]
        LoomScreens.present(id, context: context, state: state, window: window, trust: screen.trust, onResult: { result?(.list([tag, $0])) })
        screen.leave()
    }
    libraries.implementAction("ui.pickContact") { args, call in
        guard args.count == 3, let context = account(call), let ids = args[2].asList else { return }
        let excluded = ids.compactMap { Int64($0.text).map(PeerId.init) }
        guard excluded.count == ids.count else { return }
        let selection = LoomPeerPicker.present(window: context.window, context: context, title: args[1].text, source: .contacts(settings: [.contacts, .remote, .excludeBots], excludePeerIds: excluded), limit: 1)
        _ = (selection |> take(1) |> deliverOnMainQueue).startStandalone(next: { peers in
            if let peer = peers.first { call.send(args[0].text, [.string(String(peer.toInt64()))]) }
        })
    }
    libraries.implementAction("ui.pickPeer") { args, call in
        guard (4...5).contains(args.count), let context = account(call), let target = window(call), let kinds = args[2].asList, let ids = args[3].asList else { return }
        let excluded = ids.compactMap { Int64($0.text).map(PeerId.init) }
        guard excluded.count == ids.count else { return }
        let options: [String: PeerPickerSettings] = ["contacts": .contacts, "bots": .bots, "groups": .groups, "channels": .channels, "remote": .remote]
        let settings = kinds.reduce(into: PeerPickerSettings()) { $0.formUnion(options[$1.text] ?? []) }
        _ = (LoomPeerPicker.present(window: target, context: context, title: args[1].text, source: .chats(settings: settings, excludePeerIds: excluded), limit: 1) |> take(1) |> mapToSignal { peerIds -> Signal<EnginePeer?, NoError> in
            guard let peerId = peerIds.first else { return .single(nil) }
            return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        } |> deliverOnMainQueue).startStandalone(next: { peer in
            if let peer { call.send(args[0].text, [.string(String(peer.id.toInt64())), .record(LoomPeerRecord.name(peer))] + args.dropFirst(4)) }
        })
    }
    accountAction("ui.pickMember") { context, args, call in
        guard args.count >= 3, let id = Int64(args[1].text).map(PeerId.init) else { return }
        let participants = Atomic<[PeerId: RenderedChannelParticipant]>(value: [:])
        let source: PeerPickerSource = id.namespace == Namespaces.Peer.CloudGroup ? .groupMembers(peerId: id, participants: participants) : .channelMembers(peerId: id, manager: context.peerChannelMemberCategoriesContextsManager, participants: participants)
        let pick = LoomPeerPicker.present(window: context.window, context: context, title: args[2].text, source: source, limit: 1, confirmation: { ids in
            PeerModerationLoomScreens.validateDemotableParticipant(context: context, participant: ids.first.flatMap { id in participants.with { $0[id] } })
        })
        _ = (pick |> then(.single([])) |> take(1) |> deliverOnMainQueue).startStandalone(next: { ids in
            let visible: (PeerId) -> Bool = HiddenChatsContext.context(for: context.account).current.isVisible
            let member = ids.first(where: visible)
            var values: [Value] = [member.map { .string(String($0.toInt64())) } ?? .null]
            if args.count == 4, args[3].text == "restrict" { values.append(LoomAppDataAccountBackend.ban(member.flatMap { id in participants.with { $0[id]?.participant } }, visible: visible)) }
            call.send(args[0].text, values)
        })
    }
    libraries.implementAction("app.openSystemSettings") { args, _ in
        let panes: [String: SystemSettingsCategory] = ["notifications": .notifications, "microphone": .microphone, "camera": .camera, "speechRecognition": .speechRecognition, "sharing": .sharing, "accessibility": .accessibility, "storage": .storage]
        if let pane = args.first.flatMap({ panes[$0.text] }) { openSystemSettings(pane) }
    }
    libraries.implementAction("app.exportTheme") { args, _ in
        let palette = theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper)
        guard let name = args.first?.asString else { return exportPalette(palette: palette.withUpdatedName(theme.cloudTheme?.title ?? palette.name)) }
        exportPalette(palette: palette.withUpdatedName(name)) { path in
            if let path { Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        }
    }
    accountAction("navigate.savedChat") { context, args, _ in
        guard let threadId = args.first.flatMap({ Int64($0.text) }) else { return }
        let origin = makeThreadIdMessageId(peerId: context.peerId, threadId: threadId)
        let thread = ChatReplyThreadMessage(peerId: context.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: false, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
        if let controller = LoomScreens.controller("chat.screen", context: context, state: ["additional": .bool(true)], native: ["location": ChatLocation.thread(thread), "mode": ChatMode.thread(mode: .savedMessages(origin: origin))]) as? LoomScreenController {
            context.bindings.rootNavigation().push(controller)
        }
    }
    accountAction("navigate.savedPreview") { context, args, _ in
        guard !context.isFrozen, let id = args.first.flatMap({ Int64($0.text) }) else { return }
        ChatListRowItem.previewSavedChat(peerId: context.peerId, threadId: id, context: context)
    }
    accountAction("navigate.savedWindow") { context, _, _ in
        if !context.isFrozen { AppActions.perform(.chatListOpenPeerInNewWindow, context, context.peerId) }
    }
    libraries.implementAction("app.chatListMenu") { args, _ in
        guard let event = args.last?.asString, let screen = AnalyticsScreen(rawValue: args[0].text) else { return }
        if event == "open" {
            Analytics.shared.send(AnalyticsEvents.menuOpen(menu: .chatListItem, screen: screen, via: .rightClick))
        } else if let item = AnalyticsMenuItems.ChatListItem(rawValue: event) {
            Analytics.shared.send(AnalyticsEvents.menuSelect(chatListItem: item, screen: screen))
        }
    }
    libraries.implementAction("app.analyticsScreen") { args, call in
        guard let screen = call.ownerScreen, let id = args.first?.asString, let value = AnalyticsScreen(rawValue: id), screen.analyticsScreen != value else { return }
        screen.analyticsScreen = value
        Analytics.shared.screens.show(ObjectIdentifier(screen), screen: value)
    }
    accountAction("ui.pickFolder") { context, args, call in
        guard let event = args.first?.asString else { return }
        FeatureFilePanelsHooks.selectFolder(for: context.window) { path in
            guard !path.isEmpty else { return }
            call.send(event, [.record(["path": .string(path)])])
        }
    }
    libraries.implementAction("ui.dragPoint") { args, call in
        guard args.count == 2, let view = call.origin as? LoomView, let target = view.element(id: args[0].text), let event = Platform.current.input.currentEvent, event.kind == .mouseDragged, event.hostWindow === view.window else { return }
        let frame = view.rect(of: target), point = view.convert(event.locationInWindow, from: nil)
        if frame.contains(point), view.bounds.contains(point) { call.send(args[1].text, [.record(["x": .double(point.x - frame.minX), "y": .double(point.y - frame.minY)])]) }
    }
    accountAction("ui.pickStatusEmoji") { context, args, call in
        guard args.count == 2, let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: args[1].text) else { return }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: LoomScreenController.owner(of: view)?.analyticsContext ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard let picker = AppEmojiPicker(context, mode: .status, ignorePremium: true, glassSurface: true, analyticsScreen: .appEmojiPicker, analyticsContext: origin, sendAnimatedEmoji: { sticker, _, _, _, _ in
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            call.send(args[0].text, [.string(String(sticker.file.fileId.id))])
            LoomPopovers.closeAll(in: context.window)
        }) else { return }
        LoomPopovers.show(picker.controller, for: anchor)
    }
    accountAction("ui.pickCalendarDay") { context, args, call in
        guard args.count == 3, let view = call.origin as? LoomView, let anchor = view.element(id: args[1].text) else { return }
        let frame = view.rect(of: anchor)
        let state = args[2].asDouble.map { ["initialDate": Value.int(Int($0))] } ?? [:]
        guard let controller = LoomScreens.controller("calendar.picker", context: context, state: state, onResult: { result in
            guard let seconds = result.asDouble else { return }
            let calendar = Calendar.current, start = calendar.startOfDay(for: Date(timeIntervalSince1970: seconds))
            let next = calendar.dateInterval(of: .day, for: start)?.end
            call.send(args[0].text, [.record(["start": .int(Int(start.timeIntervalSince1970)), "next": next.map { .int(Int($0.timeIntervalSince1970)) } ?? .null])])
        }) as? LoomScreenHost else { return }
        LoomPopovers.show(controller, in: view, element: args[1].text, edge: .maxY, inset: NSMakePoint(frame.width - controller.frame.width, -frame.height), isStatic: true)
    }
    libraries.implementAction("ui.publish") { args, call in
        guard let screen = call.ownerScreen else { return }
        if let publish = screen.onPublish { publish(args.first ?? .null) } else { screen.onResult?(args.first ?? .null) }
    }
    libraries.implementAction("ui.done") { args, call in (call.origin as? PlatformHost).flatMap(LoomScreenController.owner(of:))?.finish(args.first ?? .null) }
    libraries.implementAction("ui.push") { args, call in
        guard let (screen, id, state) = page(args, call) else { return }
        screen.pushPage(id, state: state, event: args.count > 2 ? args[2].text : "")
    }
    libraries.implementSource("device.systemName") { _, _, update in
        update(.string(ApiEnvironment.systemDeviceModel ?? ""))
        return {}
    }
    accountAction("ui.pickNumber") { context, args, call in
        guard args.count == 5, let event = args[0].asString else { return }
        LoomScreens.present("input.number", context: context, state: ["promptTitle": .record(["text": .string(args[2].text)]), "button": .record(["title": .string(args[4].text)]), "placeholder": .string(args[3].text), "base": args[1].asInt.map(Value.int) ?? .null]) {
            call.send(event, [$0.asInt.map(Value.int) ?? .null])
        }
    }
    accountAction("ui.pickValue") { context, args, call in
        guard args.count == 4, let items = args[3].asList else { return }
        let values: [(String, String)] = items.compactMap {
            guard case let .record(row) = $0, let title = row["title"]?.asString, let id = row["id"]?.asString else { return nil }
            return (title, id)
        }
        LoomScreens.present("input.values", context: context, state: ["promptTitle": .record(["text": .string(args[1].text)]), "values": .list(values.map { .record(["title": .string($0.0)]) })], window: call.ownerScreen?.loomView?.window as? HandlerWindow ?? context.window) {
            if let index = $0.asInt, values.indices.contains(index) { call.send(args[0].text, [.string(values[index].1)]) }
        }
    }
    libraries.implementAction("ui.balanceHaptic") { _, _ in Platform.current.haptics.perform(.levelChange, performanceTime: .default) }
    accountAction("ui.confirmGiftSale") { context, args, call in
        guard args.count == 3, let amount = args[1].asInt, amount > 0, args[2] == "stars" || args[2] == "ton",
              let sale: GiftSaleRequest = call.ownerScreen?.hostObject("giftSale"), let confirmation = sale.confirmation else { return }
        let price = CurrencyAmount(amount: .init(value: Int64(amount), nanos: 0), currency: args[2] == "ton" ? .ton : .stars)
        showModalAlert(for: window(call) ?? context.window, data: confirmation(price), completion: { _ in call.send(args[0].text, [args[1], args[2]]) })
    }
    accountAction("ui.insertEmoji") { context, args, call in
        guard args.count >= 2, let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: args[1].text) else { return }
        let event = args.count > 2 ? args[2].asString : nil
        let input = LoomRichInputControl.find(in: view, id: args[0].text)
        guard input != nil || event != nil else { return }
        guard let picker = AppEmojiPicker(context, ignorePremium: true, analyticsScreen: .appEmojiPicker, sendEmoji: { [weak input] text, _ in
            if let event { call.send(event, [.string(text), .null]) } else { input?.insert(.init(string: text)) }
        }, sendAnimatedEmoji: { [weak input] sticker, _, _, _, _ in
            let file = sticker.file._parse()
            let text = file.customEmojiText ?? file.stickerText ?? clown
            if let event { call.send(event, [.string(text), .string(String(file.fileId.id))]) } else { input?.insert(.animated(file, text: text)) }
        }) else { return }
        LoomPopovers.show(picker.controller, for: anchor)
    }
    libraries.implementAction("ui.focusVisible") { args, call in
        guard let id = args.first?.asString else { return }
        DispatchQueue.main.async { [weak screen = call.ownerScreen] in
            guard let view = screen?.loomView, view.window != nil else { return }
            view.reveal(id: id, animated: false, flash: false)
            view.focusField(id: id)
        }
    }
    accountAction("ui.pickPeers") { context, args, call in
        guard args.count == 2, let event = args[0].asString, case let .record(options) = args[1] else { return }
        let strings: (String) -> [String] = { key in (options[key]?.asList ?? []).prefix(500).compactMap(\.asString) }
        if options["kind"] == .string("users") {
            let ids = (options["exclude"]?.asList ?? []).compactMap { Int64($0.text).map(PeerId.init) }
            let selection = LoomPeerPicker.present(window: context.window, context: context, title: options["title"]?.text ?? "", source: .contacts(settings: [.contacts, .remote], excludePeerIds: ids))
            _ = (selection |> take(1)).startStandalone(next: { peers in call.send(event, [.list(peers.map { .string(String($0.toInt64())) })]) })
            return
        }
        let limit = min(max(options["limit"]?.asInt ?? 100, 1), 500)
        BusinessChatPicker.pick(context: context, options: .init(categories: strings("categories"), selected: strings("selected"), limit: limit,
                                                                 categoriesTitle: options["categoriesTitle"]?.text ?? "", chatsTitle: options["chatsTitle"]?.text ?? "",
                                                                 limitText: options["limitText"]?.text ?? "")) { picked in
            call.send(event, [.list(picked.map(Value.string))])
        }
    }
    accountAction("navigate.businessMessage") { context, args, _ in
        guard let kind = args.first?.asString, kind == "away" || kind == "greetings" else { return }
        BusinessCustomChats.openMessage(context: context, away: kind == "away", shortcutId: args.count > 1 ? args[1].asInt.flatMap(Int32.init(exactly:)) : nil)
    }
    accountAction("widgetHiddenSpace.hideChats") { context, _, _ in HiddenChatsEntry.shared.addChats?(context.account) }
    accountAction("widgetHiddenSpace.leave") { context, _, _ in HiddenChatsEntry.shared.leave?(context.account) }
    accountAction("app.pickQuickReaction") { context, args, call in
        guard let id = args.first?.text, let anchor = (call.origin as? LoomView)?.popoverAnchor(id: id) else { return }
        let picked: (TelegramMediaFile) -> Void = { file in
            SettingsNotices.show("reactionPicked", [file.stickerText.map(Value.string) ?? .null, .int(Int(file.fileId.id)), .bool(context.isPremium)], context: context)
        }
        LoomScreens.popover("premium.status", for: anchor, context: context, state: ["mode": .string("reaction")], native: ["reactionCallback": picked])
    }
    libraries.implementAction("app.presentModal") { args, call in
        guard let (screen, id, state) = page(args, call), let context = account(call) else { return }
        let source: LoomModalSource = args.count > 2 && !args[2].text.isEmpty ? (call.origin as? LoomView).map { .element(args[2].text, in: $0) } ?? .automatic : .automatic
        var result = Value.null
        let closed: (() -> Void)? = args.count > 3 ? { call.send(args[3].text, [result]) } : nil
        if LoomScreens.present(id, context: context, state: state, source: source, window: window(call), trust: screen.trust, onResult: closed == nil ? nil : { result = $0 }, onClose: closed) == nil { closed?() }
    }
    libraries.implementAction("app.closeModal") { args, call in
        guard let screen = call.ownerScreen else { return }
        if args.first == .bool(true), let modal = screen.hostModal as? LoomScreenModal {
            modal.closeDirectly(animationType: .noMorph)
        } else { screen.finish(.null) }
    }
    libraries.implementAsync("app.previewLocation") { args, call in
        guard let context = account(call), let address = args.first?.asString, !address.isEmpty, address.utf8.count <= 1024 else { return call.reply(.bool(false)) }
        let signal = LocationNavigation.preview(context, address: address)
        let disposable = (signal |> deliverOnMainQueue |> take(1)).start(next: { preview in
            guard let preview, let window = window(call) else { return call.reply(.bool(false)) }
            LoomScreens.present(preview, for: window)
            call.reply(.bool(true))
        }, completed: { call.reply(.bool(false)) })
        call.onCancel { disposable.dispose() }
    }
    libraries.implementAction("ui.open") { args, call in
        guard let (screen, id, state) = page(args, call) else { return }
        let presentation = args.count > 2 ? LoomScreenPresentation(rawValue: args[2].text) ?? .automatic : .automatic
        let onResult: ((Value) -> Void)? = args.count > 3 ? args[3].asString.map { event in { call.send(event, [$0]) } } : nil
        if let context = account(call) {
            LoomScreens.open(id, context: context, state: state, presentation: presentation, trust: screen.trust, navigation: screen.navigationController, onResult: onResult)
        } else if let controller = LoomScreens.controller(id, environment: screen.environment, account: nil, state: state, trust: screen.trust, onResult: onResult) as? LoomScreenHost {
            _ = LoomScreens.present(controller, presentation: presentation, push: { screen.navigationController?.push($0) }, show: { if let win = window(call) { LoomScreens.present($0, for: win) } })
        }
    }
    libraries.implementAsync("ui.pickStorageExceptions") { args, call in
        let categories: [String: CacheStorageSettings.PeerStorageCategory] = ["privateChats": .privateChats, "groups": .groups, "channels": .channels, "stories": .stories]
        guard args.count == 2, let context = account(call), let category = categories[args[0].text] else { return call.reply(.null) }
        call.waiveTimeout()
        let excluded = Set((args[1].asList ?? []).compactMap { Int64($0.text).map(PeerId.init) })
        var picked = false
        guard let modal = LoomScreens.modal("share.modal", context: context, native: ["share": DataUsageAddExceptionCallbackObject(context, category: category, excluded: excluded, callback: { peerIds in
            picked = true
            call.reply(.list(peerIds.map { .string(String($0.toInt64())) }))
            return .complete()
        }), "completion": { (_: Bool) in
            if !picked { call.reply(.null) }
        }]) else { return call.reply(.null) }
        LoomScreens.present(modal, for: context.window)
    }
    libraries.implementAsync("ui.confirmDestructive") { args, call in
        guard args.count == 3, let window = window(call) else { return call.reply(.bool(false)) }
        call.waiveTimeout()
        confirmLockdownDestructiveAction(for: window, title: args[0].text, information: args[1].text, action: args[2].text) { call.reply(.bool($0)) }
    }
    windowAction("ui.confetti") { window, args, _ in FeatureSceneEffectsHooks.playConfetti(for: window, stars: args.first == .bool(true)) }
    windowAction("ui.info") { window, args, _ in LoomAppUI.info(args[0].text, for: window) }
    windowAction("ui.success") { window, args, _ in LoomAppUI.success(for: window, seconds: args.first?.asDouble ?? 1.0) }
    libraries.implementAction("ui.beep") { _, _ in Platform.current.sounds.beep() }
    libraries.implementAction("ui.shake") { args, call in (call.origin as? LoomView)?.shake(id: args[0].text, silent: args.count > 1 && args[1].isTruthy) }
    libraries.implementAction("ui.shakeWhole") { args, call in (call.origin as? LoomView)?.shakeWhole(id: args[0].text) }
    libraries.implementAction("ui.structuralAnimation") { args, call in
        guard let seconds = args.first?.asDouble, seconds.isFinite else { return }
        (call.origin as? LoomView)?.structuralAnimation = min(max(seconds, 0), 2)
    }
    libraries.implementAction("ui.focus") { args, call in
        guard let view = call.origin as? LoomView, view.focusField(id: args[0].text), args.count > 1, args[1].isTruthy else { return }
        Platform.current.application.sendAction(named: "selectAll:", from: nil)
    }
    libraries.implementAction("ui.unfocus") { _, call in
        guard let view = call.origin as? LoomView else { return }
        DispatchQueue.main.async { [weak view] in if let view, view.focusedFieldId != nil { _ = view.window?.makeFirstResponder(nil) } }
    }
    libraries.implementSource("ui.recordKeys") { args, call, update in
        guard args.first?.isTruthy == true else { return {} }
        let monitor = Platform.current.input.monitorLocal(matching: .keyDown) { [weak view = call.origin as? LoomView] event in
            guard LoomModals.recordsKey(event, for: view) else { return event }
            if !event.isARepeat {
                LoomRecordedKeys.presses += 1
                update(.record(["key": .string(KeyboardShortcut(event: event)?.text ?? ""), "press": .int(LoomRecordedKeys.presses)]))
            }
            return nil
        }
        return { monitor?.cancel() }
    }
    libraries.implementSource("ui.after") { args, _, update in
        update(.bool(false))
        let item = DispatchWorkItem { update(.bool(true)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, args.first?.asDouble ?? 0), execute: item)
        return { item.cancel() }
    }
    libraries.bindAction("ui.scrollTop") { (animated: Bool, call: LoomCall) in
        guard let view = call.origin as? LoomView, let scroll = view.firstScroll(), scroll.scrollOffset.y != 0 else { return }
        view.scroll(scroll, toOffset: 0, animated: animated)
    }
    libraries.bindAction("ui.reveal") { (id: String, flash: Bool?, animated: Bool?, call: LoomCall) in
        guard let view = call.origin as? LoomView, !id.isEmpty else { return }
        if animated == false { _ = view.reveal(id: id, animated: false, flash: flash ?? true) }
        else { view.revealWhenReady(id: id, flash: flash ?? true) }
    }
    libraries.implementAction("ui.revealMinimal") { args, call in
        guard let view = call.origin as? LoomView, let id = args.first?.text, !id.isEmpty, args.count > 1 else { return }
        view.revealMinimalWhenReady(id: id, edge: args[1].text, previous: args.count > 2 ? args[2].text : nil)
    }
    windowAction("ui.toast") { window, args, call in _ = LoomToast.present(LoomToastCall.request(args, call), for: window) }
    windowAction("ui.alert") { window, args, call in
        let event = args.count > 2 ? args[2].text : ""
        LoomAppUI.toast(args[0].text, button: args.count > 1 && !args[1].text.isEmpty ? args[1].text : nil, for: window, callback: { _ in if !event.isEmpty { call.send(event, []) } })
    }
    libraries.implementAction("ui.closeModals") { args, call in
        if args.first?.isTruthy == true { if let win = window(call) { LoomModals.closeAll(in: win) } } else { LoomModals.closeAll() }
    }
    libraries.implementAction("ui.menu") { args, call in
        guard args.count >= 2, let view = call.origin as? LoomView else { return }
        let hoverEvent = args.count > 2 ? args[2].text : ""
        let hover: ((Value) -> Void)? = hoverEvent.isEmpty ? nil : { call.send(hoverEvent, [$0]) }
        let events = LoomMenuEvents(args.count > 3 ? args[3] : .null)
        let context = account(call)
        let media = LoomMediaControl.menuFactory(context)
        loomShowMenu(view, LoomMenuItem.parse(args[1]), context: context?.loomUI.context ?? telegramLoomUI.context, media: media, placement: args.count > 3 ? args[3] : .null, hover: hover,
                     slide: events.slide.map { name in { item, value, final in call.send(name, [item.reply, .double(value), .bool(final)]) } } ?? loomMenuSlider(call),
                     open: events.open.map { name in { call.send(name, []) } },
                     close: events.close.map { name in { call.send(name, []) } },
                     more: events.more.map { name in { call.send(name, [$0]) } }) { call.send(args[0].text, [$0]) }
    }
    libraries.implementAction("ui.menuUpdate") { args, call in
        guard let items = args.first, let view = call.origin as? LoomView else { return }
        view.updateMenu(LoomMenuItem.parse(items), hasIcon: { LocalAnimatedSticker(rawValue: $0) != nil })
    }
    libraries.implementAsync("ui.menu") { args, call in
        guard let items = args.first, let view = call.origin as? LoomView else { call.reply(.null); return }
        let context = account(call)
        let media = LoomMediaControl.menuFactory(context)
        var replied = false
        let reply: (Value) -> Void = { value in
            guard !replied else { return }
            replied = true
            call.reply(value)
        }
        guard let presenter = loomShowMenu(view, LoomMenuItem.parse(items), context: context?.loomUI.context ?? telegramLoomUI.context, media: media, slide: loomMenuSlider(call), send: reply) else {
            reply(.null)
            return
        }
        let closed = presenter.onClose
        presenter.onClose = {
            closed?()
            reply(.null)
        }
    }
    libraries.implementAction("ui.popover") { args, call in
        guard args.count == 3, args[1].text == "sticker", let view = call.origin as? LoomView, let context = account(call), let screen = LoomScreenController.owner(of: view), view.element(id: args[0].text) != nil else { return }
        let key = "ui.popover.sticker"
        guard let picker = screen.hostObject(key) ?? (LoomScreens.controller("entertainment.stickers", context: context, state: ["mode": "intro"]) as? LoomScreenController) else { return }
        _ = screen.hostObject(key) { picker }
        picker.onResult = { [weak screen, weak picker] result in
            if let screen, case let .record(record) = result, let file = picker?.stickerFiles.file(record["file"]?.text ?? "") {
                call.send(args[2].text, [.string(screen.stickerFiles.register(file))])
            }
        }
        LoomPopovers.show(picker, in: view, element: args[0].text, edge: .maxY, isStatic: true)
    }
    libraries.implementAction("ui.pass") { _, call in (call.origin as? PlatformHost).flatMap(LoomScreenController.owner(of:))?.passKey() }
    libraries.implementAction("ui.pickDate") { args, call in
        guard args.count >= 4, let context = account(call), let window = window(call) else { return }
        let start = LoomDatePick.start(current: args[1], ahead: args.count > 4 ? args[4] : nil, now: Date())
        let request: DateSelectorRequest
        if args.count > 5, !args[5].text.isEmpty {
            request = .dateAction(title: args[2].text, doneTitle: args[3].text, action: args[5].text) { call.send(args[0].text, [.null]) }
        } else { request = .date(title: args[2].text, doneTitle: args[3].text) }
        AppActions.perform(.featureSelectDate, context, (window, start, nil, request, nil, { date, _ in
            call.send(args[0].text, [.int(Int(date.timeIntervalSince1970))])
        }, nil, nil))
    }
    libraries.implementAction("ui.pickDay") { args, call in
        guard args.count >= 3, let context = account(call), let view = call.origin as? LoomView, let win = view.window as? HandlerWindow, !LoomPopovers.has(in: win), view.element(id: args[1].text) != nil else { return }
        let now = Date().timeIntervalSince1970, limit = args.count > 3 ? args[3].asDouble.map { Value.int(Int(now + $0 * 86400)) } : nil
        guard let controller = LoomScreens.controller("calendar.picker", context: context, state: ["initialDate": .int(Int(args[2].asDouble ?? now)), "onlyFuture": true, "limitDate": limit ?? .null], onResult: { call.send(args[0].text, [$0]) }) as? LoomScreenHost else { return }
        controller.analyticsContext = LoomScreenController.owner(of: view)?.hostModal?.analyticsContext ?? Analytics.shared.unresolvedContext()
        LoomPopovers.show(controller, in: view, element: args[1].text, edge: .maxY, inset: NSMakePoint(-8, -60))
    }
    libraries.implementAction("ui.pickTimeRange") { args, call in
        guard args.count == 5, let context = account(call), args[1].asInt != nil, args[2].asInt != nil,
              let labels = args[4].asList, labels.count == 3 else { return }
        LoomScreens.open("app.time_range_picker", context: context, state: [
            "heading": ["text": args[3]], "saveButton": ["title": labels[0]],
            "from": args[1], "to": args[2], "fromLabel": labels[1], "toLabel": labels[2]
        ], presentation: .modal) { result in
            if let times = result.asList, times.count == 2 { call.send(args[0].text, times) }
        }
    }
    libraries.implementAction("ui.pickLocation") { args, call in
        guard args.count == 3, let context = account(call) else { return }
        let current = args[1].asDouble.flatMap { lat in args[2].asDouble.flatMap { PlatformCoordinate(latitude: lat, longitude: $0) } }
        LocationNavigation.showBusinessPicker(context: context, current: current) { call.send(args[0].text, [.double($0.latitude), .double($0.longitude)]) }
    }
    libraries.implementAsync("app.geocode") { args, call in
        guard args.count == 2, let lat = args[0].asDouble, let lon = args[1].asDouble else { return call.reply(.string("")) }
        let disposable = (LocationNavigation.reverseGeocodeAddress(latitude: lat, longitude: lon) |> deliverOnMainQueue).startStandalone(next: { call.reply(.string($0 ?? "")) })
        call.onCancel { disposable.dispose() }
    }
    libraries.implementAsync("app.copyImage") { args, call in
        let cancel = renderImage(args, call) { image in call.reply(.bool(image.map { Platform.current.pasteboard.write(fileURLs: [], images: [PlatformImage($0)]) } ?? false)) }
        call.onCancel { cancel() }
    }
    libraries.implementAction("app.saveImage") { args, call in
        guard args.count == 4, let window = window(call), let fileName = args[3].asString, !fileName.isEmpty, fileName.utf8.count <= 255 else { return }
        _ = renderImage(args, call) { image in
            guard let file = image.flatMap(writePNG) else { return }
            FeatureFilePanelsHooks.savePanel(file: file.path, ext: "png", for: window, defaultName: fileName, completion: { _ in try? FileManager.default.removeItem(at: file) })
        }
    }
    libraries.implementAction("app.shareImage") { args, call in
        guard args.count == 4, let context = account(call), let window = window(call), let text = args[3].asString, text.utf8.count <= 4096 else { return }
        _ = renderImage(args, call) { image in
            guard let file = image.flatMap(writePNG), let share = LoomScreens.modal("share.modal", context: context, native: ["share": LoomShareObject(context, path: file.path, link: text)]) else { return }
            LoomScreens.present(share, for: window)
        }
    }
    accountAction("account.add") { context, _, _ in context.sharedContext.beginNewAuth(testingEnvironment: Platform.current.input.currentEvent?.modifiers.contains(.command) == true) }
    accountAction("account.logout") { context, _, _ in
        _ = logoutFromAccount(id: context.account.id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
        FastSettings.clear_uuid(context.account.id.int64)
    }
    accountSource("account.canAdd") { context, _, _, update in
        let disposable = (context.sharedContext.activeAccountsWithInfo |> deliverOnMainQueue).start(next: { update(.bool($0.accounts.count < 3)) })
        return { disposable.dispose() }
    }
    libraries.implementAsync("account.logoutWarning") { _, call in
        guard let context = account(call) else { call.reply(.null); return }
        guard #available(macOS 10.15, *) else { call.reply(.record(["balance": .null])); return }
        let disposable = (WalletUI.walletLogoutWarningBalance(walletContext: context.walletContext, appConfiguration: context.appConfiguration) |> take(1) |> deliverOnMainQueue).start(next: { call.reply(.record(["balance": $0.map { .int(Int($0)) } ?? .null])) }, completed: { call.reply(.null) })
        call.onCancel { disposable.dispose() }
    }
    accountAction("navigate.passcode") { context, _, _ in
        LoomScreens.open("settings.passcode_settings", context: context, presentation: .push)
    }
    accountAction("navigate.storage") { context, _, _ in pushController(LoomScreens.controller("storage.usage", context: context) as? LoomScreenHost, on: context) }
    accountAction("navigate.changePhone") { context, _, _ in
        LoomScreens.open("settings.phone.intro", context: context, presentation: .modal)
    }
    accountAction("navigate.support") { context, _, _ in
        _ = pendingToast(context.engine.peers.supportPeerId() |> take(1), for: context.window).start(next: { peerId in
            if let peerId { openChatWithLockdown(context, peerId: peerId) }
        })
    }
    accountAction("navigate.faq") { context, _, _ in openFaq(context: context) }
    accountAction("navigate.editSavedTag") { context, args, call in
        guard args.count >= 2, let reaction = LoomAppDataAccountBackend.reaction(args[0]), let window = window(call) else { return }
        ChatNavigationHooks.shared.showEditTagLabelObserved(context, reaction, args[1].text, analyticsContext: call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext(), entry: args.count > 2 && args[2].text == "searchTagMenu" ? .searchTagMenu : nil) { LoomScreens.present($0, for: window) }
    }
    accountAction("navigate.premium") { context, args, call in
        guard let window = window(call) else { return }
        let source = PremiumLogEventsSource(loomName: args.first?.text ?? "")
        let presentation = args.count > 2 && args[2].text == "dark" ? TelegramThemeHooks.shared.darkAppearance() : theme
        let anchor = args.count > 3 ? args[3].text : nil
        prem(with: LoomScreens.controller("premium.boarding", context: context, state: ["openFeatures": .bool(args.count > 1 && args[1].isTruthy)], native: ["source": source, "theme": presentation, "analytics": call.ownerScreen?.analyticsContext as Any]), for: window, morphSource: anchor.map { id in { [weak view = call.origin as? LoomView] in view?.interactionView(id: id) } })
    }
    libraries.implementAction("navigate.communityRequests") { _, call in communityDialogs(call)?.openRequests() }
    libraries.implementAction("navigate.editCommunity") { _, call in communityDialogs(call)?.edit() }
    libraries.implementAction("ui.pickCommunityChat") { args, call in communityDialogs(call)?.pick(args[0].text, call) }
    libraries.implementAction("navigate.addCommunityChat") { args, call in if let peer = communityPeer(args) { communityDialogs(call)?.add(peer) } }
    accountAction("navigate.communityForum") { context, args, _ in
        if let peer = communityPeer(args) { ForumUI.open(peer, addition: false, context: context, fullWidth: true) }
    }
    libraries.implementAction("navigate.communityChat") { args, call in
        guard let peer = communityPeer(args) else { return }
        var message: MessageId?
        if args.count >= 3, let id = Int32(args[1].text), let namespace = Int32(args[2].text) {
            message = MessageId(peerId: peer, namespace: namespace, id: id)
        }
        communityDialogs(call)?.open(peer, message: message, thread: args.count == 4 ? Int64(args[3].text) : nil)
    }
    libraries.implementAction("navigate.taggedMessages") { args, call in communityDialogs(call)?.showTagged(args[0].text, mine: args[1].isTruthy) }
    libraries.implementAction("ui.communityChatMenu") { args, call in
        if let peer = communityPeer(args) { communityDialogs(call)?.menu(peer, search: false, call: call) }
    }
    libraries.implementAction("ui.communitySearchMenu") { args, call in
        if let peer = communityPeer(args) { communityDialogs(call)?.menu(peer, search: true, call: call) }
    }
    libraries.implementAction("ui.rowMenuPick") { args, call in communityDialogs(call)?.select(args[0], hover: false) }
    libraries.implementAction("ui.rowMenuHover") { args, call in communityDialogs(call)?.select(args[0], hover: true) }
    libraries.implementAction("ui.showAdMenu") { _, call in (call.host() as SponsoredAdMenu?)?.show(call) }
    libraries.implementAction("navigate.topUpInvoice") { _, call in (call.ownerScreen?.hostObject("starInvoice") as StarInvoice?)?.topUp(call) }
    accountAction("navigate.buyStars") { context, args, call in
        guard let window = window(call) else { return }
        let amount = args.first.flatMap { LoomAppData.integer($0) }.flatMap { $0 > 0 ? Int64($0) : nil }
        if let amount, let target: PaidReactionTarget = call.ownerScreen?.hostObject("paidReaction"), let peer = target.peer {
            return showStarsTopup(context: context, source: .purchase(.init(peer), amount), for: window)
        }
        AppActions.perform(.featureShowStarsPurchase, context, (window, .stars, nil, amount, nil))
    }
    accountAction("navigate.addTon") { context, args, _ in
        guard let amount = args.first.flatMap({ LoomAppData.integer($0) }), amount > 0 else { return }
        LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(amount)], presentation: .modal)
    }
    libraries.implementAsync("navigate.giftAuction") { args, call in
        guard let context = account(call), let giftId = args.first.flatMap({ LoomAppData.integer($0) }) else { return call.fail(.string("failed")) }
        let peerId = args.count > 1 ? Int64(args[1].text).map(PeerId.init) : nil
        let opened = context.giftAuctionsManager.auctionContext(for: .giftId(Int64(giftId))) |> take(1) |> deliverOnMainQueue |> castError(String.self)
            |> mapToSignal { auctionContext -> Signal<Void, String> in
                guard let auctionContext, auctionContext.gift.generic != nil else { return .fail("notExists") }
                let variants = args.count > 2 && args[2].text == "variants"
                LoomScreens.open(variants ? "stars.gift_model_builder" : "stars.auctionbid", context: context,
                    native: variants ? ["gift": auctionContext.gift] : ["request": GiftBidRequest(context: context, auction: auctionContext, peerId: peerId ?? context.peerId) as Any], window: window(call) ?? context.window)
                return .single(Void())
            }
        call.complete(opened, error: { .string($0) })
    }
    accountAction("navigate.giveaway") { context, args, call in
        guard let peerId = Int64(args[0].text).map(PeerId.init) else { return }
        let prepaidId: String? = args.count > 1 && args[1] != .null ? args[1].text : nil
        let group = args.count > 2 && args[2].isTruthy
        let prepaid: Signal<PrepaidGiveaway?, NoError> = prepaidId.map { id in
            context.engine.peers.getChannelBoostStatus(peerId: peerId) |> take(1) |> map { $0?.prepaidGiveaways.first { String($0.id) == id } }
        } ?? .single(nil)
        _ = (prepaid |> deliverOnMainQueue).startStandalone(next: { prize in
            guard prepaidId == nil || prize != nil else { return }
            LoomScreens.present("boost.giveaway", context: context, native: ["peerId": peerId, "prepaid": prize as Any, "isGroup": group], window: window(call) ?? context.window)
        })
    }
    accountAction("navigate.boost") { context, args, call in
        guard let peerId = Int64(args[0].text).map(PeerId.init) else { return }
        if args.count > 1, args[1].text == "reassign" { LoomScreens.present("boost.reassign", context: context, state: ["peer": .string(args[0].text)], window: window(call) ?? context.window); return }
        let boostSource: BoostChannelSource? = args.count > 1 ? (args[1].text == "reactions" ? .reactions : args[1].text.hasPrefix("noAds:") ? Int32(args[1].text.dropFirst("noAds:".count)).map(BoostChannelSource.noAds) : nil) : nil
        let features = boostSource == nil && args.count > 1 && args[1].isTruthy
        let peer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        _ = (combineLatest(peer, context.engine.peers.getChannelBoostStatus(peerId: peerId), context.engine.peers.getMyBoostStatus()) |> take(1) |> deliverOnMainQueue).startStandalone(next: { peer, status, myStatus in
            guard let peer, let status else { return }
            var native: [String: Any] = ["peer": peer._asPeer(), "boosts": status, "myStatus": myStatus as Any, "onlyFeatures": features]
            if let boostSource { native["infoOnly"] = true; native["source"] = boostSource }
            LoomScreens.present("boosts.overview", context: context, native: native, window: window(call) ?? context.window)
        })
    }
    accountAction("navigate.postStats") { context, args, call in
        let parts = args[0].text.split(separator: ":").map(String.init)
        guard parts.count >= 3, let peer = Int64(parts[1]).map(PeerId.init) else { return }
        let origin = (call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: peer)
        LoomScreens.open("statistics.message", context: context, state: ["peerId": .string(parts[1]), "postId": args[0], "isStory": .bool(parts[0] == "story")], native: ["analyticsContext": origin], presentation: .push)
    }
    accountAction("navigate.forward") { context, args, call in
        let parts = args[0].text.split(separator: ":").map(String.init)
        guard parts.count >= 3, let peer = Int64(parts[1]).map(PeerId.init) else { return }
        let origin = (call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: peer)
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        if parts[0] == "message", parts.count == 4, let namespace = Int32(parts[2]), let id = Int32(parts[3]) {
            openChatWithLockdown(context, peerId: peer, focusTarget: .init(messageId: MessageId(peerId: peer, namespace: namespace, id: id)), analyticsContext: origin)
        } else if parts[0] == "story", parts.count == 3, let id = Int32(parts[2]) {
            StoryModalController.ShowSingleStory(context: context, storyId: .init(peerId: peer, id: id), initialId: nil, analyticsContext: origin, waiting: ambientInlineWait(context.window))
        }
    }
    accountAction("navigate.invite") { context, args, call in
        guard let hash = args.first?.asString, !hash.isEmpty, hash.utf8.count <= 256 else { return }
        weak var target = window(call)
        execute(inapp: .joinchat(link: "", hash, context: context, callback: { peerId, _, _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                openChatWithLockdown(context, peerId: peerId)
                if let target { LoomModals.closeAll(in: target) }
            }
        }))
    }
    accountAction("navigate.giftCode") { context, args, _ in
        guard let slug = args.first?.asString, !slug.isEmpty, slug.utf8.count <= 256 else { return }
        execute(inapp: .gift(link: "", slug: slug, context: context))
    }
    accountAction("navigate.businessLink") { context, args, _ in
        guard let url = args.first?.asString, !url.isEmpty, url.utf8.count <= 256 else { return }
        BusinessLinkChats.open(context: context, url: url)
    }
    accountAction("navigate.quickReply") { context, args, _ in
        guard let shortcut = args.first?.asString, BusinessCustomChats.acceptsQuickReplyShortcut(shortcut) else { return }
        BusinessCustomChats.openQuickReply(context: context, shortcut: shortcut, id: args.count > 1 ? args[1].asInt.flatMap(Int32.init(exactly:)) : nil)
    }
    accountAction("navigate.craftModels") { _, _, call in (call.ownerScreen?.hostObject("giftCraft") as GiftCraftMedia?)?.models(call) }
    accountAction("navigate.craftPicker") { _, args, call in
        guard let slot = args[0].asInt, let ids = args[1].asList, ids.count <= 4, let media: GiftCraftMedia = call.ownerScreen?.hostObject("giftCraft") else { return }
        media.pick(slot, ids.map(\.text), args[2].isTruthy, call)
    }
    accountAction("navigate.giftItem") { _, args, call in
        if args[0] == "marketplace", args[1] == "", let order: GiftOrder = call.ownerScreen?.hostObject("giftOrder") { return order.marketplace(call) }
        (call.ownerScreen?.hostObject("giftCatalog") as GiftCatalogAssets?)?.open(args[0].text, id: args[1].text, call: call)
    }
    accountAction("navigate.giftStore") { context, args, call in
        guard let giftId = args.first.flatMap({ LoomAppData.integer($0) }), let window = window(call) else { return }
        _ = (context.engine.payments.cachedStarGifts() |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak window] gifts in
            guard let window, let gift = gifts?.lazy.compactMap(\.generic).first(where: { $0.id == Int64(giftId) }) else { return }
            if let modal = LoomScreens.modal("stars.marketplace", context: context, native: ["gift": gift]) { LoomScreens.present(modal, for: window) }
        })
    }
    windowAction("navigate.link") { window, args, _ in
        guard let url = URL(string: args[0].text), loomOpenableLinkSchemes.contains(url.scheme?.lowercased() ?? "") else { return }
        confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: args[0].text, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) {
            if $0 { Platform.current.workspace.open(url) }
        }
    }
    accountAction("navigate.aiChat") { context, _, _ in openAIAssistantChat(context) }
    accountAction("navigate.openChat") { context, args, call in
        guard args.count == 2, let raw = Int64(args[0].text), (0..<(1 << 59)).contains(raw) else { return }
        let peer = PeerId(raw), switcher = call.ownerScreen?.screenId == "quick.switcher", animated = !switcher || context.layout == .single
        let link = AppActions.perform(.chatListInApp, context, (args[1].text, peer)) ?? nil
        let message = link?.postId.map { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: $0) }
        navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peer), focusTarget: .init(messageId: message), additional: !switcher, animated: animated, navigationStyle: animated ? nil : ViewControllerStyle.none)
    }
    accountAction("navigate.openTopic") { context, args, _ in
        guard args.count == 2, let raw = Int64(args[0].text), (0..<(1 << 59)).contains(raw), let thread = Int64(args[1].text) else { return }
        _ = ForumUI.openTopic(thread, peerId: PeerId(raw), context: context, animated: true)
    }
    accountAction("navigate.switchAccount") { context, args, _ in
        guard let id = args.first.flatMap({ Int64($0.text) }) else { return }
        context.sharedContext.switchToAccount(id: AccountRecordId(rawValue: id), action: nil)
    }
    accountAction("navigate.addAccount") { context, _, _ in context.sharedContext.beginNewAuth(testingEnvironment: false) }
    accountAction("navigate.mediaLimit") { context, args, _ in showPremiumLimit(context: context, type: args.first == "savedGifs" ? .savedGifs : .faveStickers) }
    accountAction("navigate.accountsLimit") { context, args, _ in showPremiumLimit(context: context, type: .accounts(args.first?.asInt ?? normalAccountsLimit)) }
    accountAction("navigate.quickSwitcher") { context, _, _ in LoomScreens.open("quick.switcher", context: context) }
    accountAction("navigate.plugins") { context, _, _ in SettingsPluginHooks.open?(context) }
    accountAction("navigate.loomDeveloper") { context, _, _ in if DeveloperLoomTools.showsInGeneralSettings { LoomDeveloperWindow.open(context: context) } }
    accountAction("navigate.export") { context, _, _ in showFullExportModal(context: context) }
    accountAction("navigate.upgradedChat") { context, args, call in
        guard args.count == 2, let screen = call.ownerScreen, let navigation = screen.navigationController, let id = Int64(args[0].text),
              let page = LoomScreens.controller(args[1].text, context: context, state: ["peerId": args[0]], trust: screen.trust) as? LoomScreenHost else { return }
        let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(PeerId(id).toInt64()))]) as! LoomScreenController
        for item in [chat, page] {
            item.navigationController = navigation
            item.loadViewIfNeeded(navigation.bounds)
        }
        _ = (combineLatest(queue: .mainQueue(), chat.ready.get(), page.ready.get()) |> filter { $0 && $1 } |> take(1)).startStandalone(next: { [weak navigation] _ in
            navigation?.removeAll()
            navigation?.push(chat, false)
            navigation?.push(page, false)
        })
    }
    accountAction("navigate.chat") { context, args, _ in
        guard let id = Int64(args[0].text) else { return }
        confirmLockdownChatNavigation(context: context, peerId: PeerId(id)) { ChatUIHooks.shared.navigateToChat(context, .peer(PeerId(id))) }
    }
    libraries.implementAction("navigate.external") { args, _ in execute(inapp: .external(link: args[0].text, false)) }
    libraries.implementAsync("navigate.lockdownMessage") { args, call in
        guard let context = account(call), let peer = Int64(args[0].text), let id = args[1].asInt else { return call.reply(.bool(false)) }
        let messageId = MessageId(peerId: PeerId(peer), namespace: Namespaces.Message.Cloud, id: Int32(clamping: id))
        openChatWithLockdown(context, peerId: messageId.peerId, focusTarget: .init(messageId: messageId), beforePush: { call.reply(.bool(true)) })
    }
    accountAction("navigate.username") { context, args, _ in
        guard !args[0].text.isEmpty else { return }
        _ = (namedPeer(args[0].text, context: context) |> deliverOnMainQueue).start(next: { peer in
            if let peer { openChatWithLockdown(context, peerId: peer.id) }
        })
    }
    accountSource("media.audio") { context, args, _, update in
        guard args.first?.isTruthy != false else { update(.record(LoomAudioObserver.record(nil))); return {} }
        let observer = LoomAudioObserver(update)
        let disposable = (context.sharedContext.inlineAudioController |> deliverOnMainQueue).start(next: { observer.attach($0) })
        return { disposable.dispose(); observer.attach(nil) }
    }
    accountAction("media.playOrPause") { context, args, call in
        guard let key = args.first?.text else { return }
        if let id = LoomAudioObserver.messageId(key), let controller = context.sharedContext.getAudioPlayer(), controller.playOrPause(id) { return }
        call.send("audioNotQueued", [.string(key)])
    }
    accountSource("peers.get") { context, args, call, update in
        let ids = (args.first?.asList ?? []).compactMap { $0.asInt.map { PeerId(Int64($0)) } ?? Int64($0.text).map(PeerId.init) }
        guard !ids.isEmpty else { update(.list([])); return {} }
        let avatars = LoomPeerRecords.avatars(call, context)
        let disposable = (combineLatest(ids.map { context.account.viewTracker.peerView($0) }) |> deliverOnMainQueue).start(next: { views in
            avatars?.update(views.compactMap(peerViewMainPeer) + views.compactMap { view in (peerViewMainPeer(view) as? TelegramChannel)?.linkedMonoforumId.flatMap { view.peers[$0] } })
            update(.list(views.compactMap { LoomPeerRecords.record($0, context) }))
        })
        return { disposable.dispose() }
    }
    accountSource("account.personalChannels") { context, _, call, update in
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
            if case let .known(value) = selected { current = value.map { String($0.peerId.toInt64()) } ?? "" }
            avatars?.update(channels.map { peerViewMainPeer($0.1) ?? $0.0.peer._asPeer() })
            let records: [Value] = channels.map { channel, view in
                let peer = channel.peer._asPeer()
                return .record([
                    "id": .string(String(peer.id.toInt64())),
                    "avatar": .string(LoomPeerAvatars.name(peer.id)),
                    "title": .string(peerViewMainPeer(view)?.displayTitle ?? ""),
                    "sourceTitle": .string(peer.displayTitle),
                    "subscribers": channel.subscriberCount.map { .int($0) } ?? .null
                ])
            }
            update(.record(["ready": .bool(true), "selected": .string(current), "channels": .list(records)]))
        })
        return { disposable.dispose() }
    }
    accountAction("account.setPersonalChannel") { context, args, _ in
        let channel = args.first.flatMap { Int64($0.text) }.map { TelegramPersonalChannel(peerId: PeerId($0), subscriberCount: nil, topMessageId: nil) }
        _ = context.engine.accountData.updatePersonalChannel(personalChannel: channel).startStandalone()
    }
    libraries.implementAction("navigate.createChannel") { _, call in account(call)?.composeCreateChannel() }
    libraries.implementAction("navigate.back") { _, call in
        guard let view = call.origin as? PlatformHost, let screen = LoomScreenController.owner(of: view) else { return }
        if let modal = screen.modal, screen.popFromStack == nil { modal.close() } else { screen.leave() }
    }
    libraries.implementAsync("ui.checkSecret") { args, call in call.ownerScreen?.checkSecret(args.first?.text ?? "", call: call) ?? call.fail(.string("unsupported")) }
    libraries.implement("app.grams") { args in
        guard let amount = args.first?.asInt else { return .null }
        return .string(formatTonAmountText(Int64(amount), maxDecimalPositions: nil))
    }
    libraries.implement("app.fiat") { args in
        guard args.count == 3, let value = args[0].asDouble, value.isFinite, let precision = args[2].asInt, (0...9).contains(precision) else { return .null }
        return .string(formatFiatValue(value, currencySymbol: args[1].text, maxDecimalPositions: precision))
    }
    libraries.implementAction("app.levelHaptic") { _, _ in Platform.current.haptics.perform(.levelChange, performanceTime: .default) }
    libraries.implement("format.currency") { args in
        guard args.count == 2, let amount = args[0].asInt else { return .null }
        return .string(formatCurrencyAmount(Int64(amount), currency: args[1].text))
    }
    LoomAppDataInstall.install(libraries)
    #if !APP_STORE
    libraries.implementSource("aiTools.state") { _, _, update in
        let tools = LoomDeveloperTools.shared
        update(tools.state)
        return tools.observe { update(tools.state) }
    }
    libraries.implementAction("aiTools.setEnabled") { args, _ in LoomDeveloperTools.shared.setEnabled(args.first?.isTruthy ?? false) }
    libraries.implementAsync("aiTools.remove") { args, call in
        guard let name = args.first?.asString else { return call.reply() }
        do {
            try LoomDeveloperTools.shared.remove(name)
            call.reply()
        } catch {
            call.fail(.string(error.localizedDescription))
        }
    }
    libraries.implementAction("aiTools.copySetup") { args, _ in if let client = args.first?.asString { _ = LoomDeveloperMCPLaunch.copy(client) } }
    libraries.implementAsync("aiTools.addToClaude") { _, call in
        let result = LoomDeveloperMCPLaunch.addToClaudeDesktop()
        LoomDeveloperMCPLaunch.claudeAdded = result == .added || result == .alreadyAdded
        switch result {
        case .added: call.reply(.string("added"))
        case .alreadyAdded: call.reply(.string("already"))
        case .notInstalled: call.reply(.string("missing"))
        case .unreadable, .failed: call.reply(.string("failed"))
        }
    }
    #endif
    return libraries
}()

private func loomMenuSlider(_ call: LoomCall) -> (LoomMenuItem, Double, Bool) -> Void {
    { item, value, final in
        guard let event = item.sliderEvent else { return }
        call.send(event, [.double(value), .bool(final)])
    }
}

private let loomOpenableLinkSchemes: Set<String> = ["http", "https", "mailto", "tg", "ton"]

private enum LoomRecordedKeys {
    static var presses = 0
}

private func communityDialogs(_ call: LoomCall) -> CommunityDialogs? {
    call.host()
}

private func communityPeer(_ args: [Value]) -> PeerId? {
    guard let id = args.first.flatMap({ Int64($0.text) }), (0..<(1 << 59)).contains(id) else { return nil }
    return PeerId(id)
}
