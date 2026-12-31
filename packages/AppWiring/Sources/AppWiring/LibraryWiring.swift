import AppAnalytics
import BusinessUI
import ChatCore
import ChatExportUI
import ChatListUI
import ChatModeTypes
import ChatUI
import Colors
import CurrencyFormat
import DataUsageUI
import FeatureNavigation
import FeatureScreensUI
import Foundation
import HiddenChats
import InAppSettings
import InlineStickerLayer
import InputDataUI
import InputTextView
import LockdownDialogs
import LoomCore
import LoomSignalBridge
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import PeerModerationUI
import PlatformServices
import PremiumUI
import SettingsUI
import StarsUI
import StatisticsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMedia
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

private let openableLinkSchemes: Set<String> = ["http", "https", "mailto", "tg", "ton"]

public enum AppLibrary {
    public static func renderImage(_ args: [Value], _ call: LoomCall, _ receive: @escaping (LoomPixelImage?) -> Void) -> () -> Void {
        guard args.count >= 3, let images = AppCall.account(call)?.loomImages, let name = args[0].asString, images.handles(name),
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

    public static func installMessageFinder(_ libraries: LoomLibraries, account: any AppAccountContext) {
        libraries.implement("finder.avatarColor") { args in
            let index = TelegramReadPeerID(args[0].text).map { Int($0.id % 7) } ?? 0
            return .string(theme.colors.peerColors(index).bottom.hexString)
        }
        libraries.implementAction("finder.open") { [weak account] args, _ in
            guard let account, let id = TelegramReadMessageID(args[0].text) else { return }
            openFinderMessage(messageID(id), threadId: args.last.flatMap { Int64($0.text) }, account: account)
        }
    }

    private static func openFinderMessage(_ id: EngineMessage.Id, threadId: Int64?, account: any AppAccountContext) {
        let hidden = HiddenChatsContext.context(for: account.account)
        let show: (Bool) -> Void = { [weak account] isForum in
            guard let account, let visibility = hidden.currentIfLoaded, !visibility.isPrivate, visibility.isVisible(id.peerId) else { return }
            if isForum, let threadId {
                account.window.makeKeyAndOrderFront(nil)
                _ = (ForumUI.openTopic(threadId, peerId: id.peerId, context: account, messageId: id) |> take(1)).start()
            } else {
                account.openChat(.peer(id.peerId), focus: .init(messageId: id))
            }
        }
        if threadId != nil, id.peerId.namespace == Namespaces.Peer.CloudChannel {
            _ = (account.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id.peerId)) |> take(1) |> deliverOnMainQueue).start(next: { peer in
                if case let .channel(channel)? = peer { show(channel.flags.contains(.isForum)) }
                else { show(false) }
            })
        } else {
            show(false)
        }
    }

    public static func install(_ libraries: LoomLibraries, localTools: Bool = false, walletBalance: @escaping (any AppAccountContext) -> Signal<Int64?, NoError>) {
        let account = AppCall.account, window = AppCall.stageWindow
        func accountAction(_ name: String, _ body: @escaping (any AppAccountContext, [Value], LoomCall) -> Void) {
            libraries.implementAction(name) { args, call in if let context = account(call) { body(context, args, call) } }
        }
        func windowAction(_ name: String, _ body: @escaping (HandlerWindow, [Value], LoomCall) -> Void) {
            libraries.implementAction(name) { args, call in if let window = window(call) { body(window, args, call) } }
        }
        func accountSource(_ name: String, _ body: @escaping (any AppAccountContext, [Value], LoomCall, @escaping (Value) -> Void) -> () -> Void) {
            libraries.implementSource(name) { args, call, update in account(call).map { body($0, args, call, update) } ?? {} }
        }
        PremiumLoomScreens.install(libraries, window: { window($0) }, account: { account($0) })
        if localTools {
            accountAction("navigate.aiChat") { context, _, _ in AppActions.perform(.chatListOpenAIAssistant, context, true) }
            accountAction("navigate.loomDeveloper") { context, _, _ in
                if DeveloperLoomTools.showsInGeneralSettings { LoomDeveloperWindow.open(context: context) }
            }
        }
        accountAction("navigate.faq") { context, _, _ in openFaq(context: context) }
        libraries.implementAction("ui.pickContact") { args, call in
            guard args.count == 3, let context = account(call), let ids = args[2].asList else { return }
            let excluded = ids.compactMap { Int64($0.text).map(EnginePeer.Id.init) }
            guard excluded.count == ids.count else { return }
            let selection = LoomPeerPicker.present(window: context.window, context: context, title: args[1].text, source: .contacts(settings: [.contacts, .remote, .excludeBots], excludePeerIds: excluded), limit: 1)
            _ = (selection |> take(1) |> deliverOnMainQueue).startStandalone(next: { peers in
                if let peer = peers.first { call.send(args[0].text, [.string(String(peer.toInt64()))]) }
            })
        }
        libraries.implementAction("ui.pickPeer") { args, call in
            guard (4...5).contains(args.count), let context = account(call), let target = window(call), let kinds = args[2].asList, let ids = args[3].asList else { return }
            let excluded = ids.compactMap { Int64($0.text).map(EnginePeer.Id.init) }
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
            guard args.count >= 3, let id = Int64(args[1].text).map(EnginePeer.Id.init) else { return }
            let participants = Atomic<[EnginePeer.Id: RenderedChannelParticipant]>(value: [:])
            let source: PeerPickerSource = id.namespace == Namespaces.Peer.CloudGroup ? .groupMembers(peerId: id, participants: participants) : .channelMembers(peerId: id, manager: context.peerChannelMemberCategoriesContextsManager, participants: participants)
            let pick = LoomPeerPicker.present(window: context.window, context: context, title: args[2].text, source: source, limit: 1, confirmation: { ids in
                PeerModerationLoomScreens.validateDemotableParticipant(context: context, participant: ids.first.flatMap { id in participants.with { $0[id] } })
            })
            _ = (pick |> then(.single([])) |> take(1) |> deliverOnMainQueue).startStandalone(next: { ids in
                let visible: (EnginePeer.Id) -> Bool = HiddenChatsContext.context(for: context.account).current.isVisible
                let member = ids.first(where: visible)
                var values: [Value] = [member.map { .string(String($0.toInt64())) } ?? .null]
                if args.count == 4, args[3].text == "restrict" { values.append(LoomAppDataAccountBackend.ban(member.flatMap { id in participants.with { $0[id]?.participant } }, visible: visible)) }
                call.send(args[0].text, values)
            })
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
        accountAction("app.pickQuickReaction") { context, args, call in
            guard let id = args.first?.text, let view = call.origin as? LoomView, let location = view.popoverLocation(id), let frame = location() else { return }
            let screen = LoomScreens.popover("premium.status", for: view.popoverAnchor(frame: frame, slot: ""), context: context, state: ["mode": .string("reaction")], tracking: location)
            let finish = screen?.onResult
            screen?.onResult = { result in
                finish?(result)
                if location() != nil, case let .record(choice) = result { call.send("reactionPicked", [choice["emoticon"] ?? .null, choice["file"] ?? .null]) }
            }
        }
        accountAction("ui.pickCalendarDay") { context, args, call in
            guard args.count == 3, let view = call.origin as? LoomView, let location = view.popoverLocation(args[1].text), let frame = location() else { return }
            let state = args[2].asInt.map { ["initialDate": Value.int($0)] } ?? [:]
            guard let controller = LoomScreens.controller("calendar.picker", context: context, state: state, onResult: { result in
                guard location() != nil, let seconds = result.asFiniteDouble, abs(seconds) < 9e18 else { return }
                let calendar = Calendar.current, start = calendar.startOfDay(for: Date(timeIntervalSince1970: seconds))
                let next = calendar.dateInterval(of: .day, for: start)?.end
                call.send(args[0].text, [.record(["start": .int(Int(start.timeIntervalSince1970)), "next": next.map { .int(Int($0.timeIntervalSince1970)) } ?? .null])])
            }) as? LoomScreenHost else { return }
            LoomPopovers.show(controller, in: view, rect: location, edge: .maxY, inset: NSMakePoint(frame.width - controller.frame.width, -frame.height), isStatic: true)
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
            guard args.count == 2, let event = args[0].asString, case let .record(options) = args[1], options["kind"] == .string("users") else { return }
            let ids = (options["exclude"]?.asList ?? []).compactMap { Int64($0.text).map(EnginePeer.Id.init) }
            let limit = options["limit"]?.asInt.map { Int32(max($0, 1)) } ?? .max
            let selection = LoomPeerPicker.present(window: context.window, context: context, title: options["title"]?.text ?? "", source: .contacts(settings: [.contacts, .remote], excludePeerIds: ids), limit: limit)
            _ = (selection |> take(1)).startStandalone(next: { peers in call.send(event, [.list(peers.map { .string(String($0.toInt64())) })]) })
        }
        libraries.implementAsync("ui.confirmDestructive") { args, call in
            guard args.count == 3, let window = window(call) else { return call.reply(.bool(false)) }
            call.waiveTimeout()
            confirmLockdownDestructiveAction(for: window, title: args[0].text, information: args[1].text, action: args[2].text) { call.reply(.bool($0)) }
        }
        windowAction("ui.confetti") { window, args, _ in FeatureSceneEffectsHooks.playConfetti(for: window, stars: args.first == .bool(true)) }
        libraries.implementAction("ui.pickDate") { args, call in
            guard args.count >= 4, let context = account(call), let window = window(call) else { return }
            let start = LoomDatePick.start(current: args[1], ahead: args.count > 4 ? args[4] : nil, now: Date())
            let request: DateSelectorRequest
            if args.count > 5, !args[5].text.isEmpty {
                request = .dateAction(title: args[2].text, doneTitle: args[3].text, action: args[5].text) { call.send(args[0].text, [.null]) }
            } else { request = .date(title: args[2].text, doneTitle: args[3].text) }
            presentDateSelector(context: context, window: window, defaultDate: start, request: request, selectedAt: { date, _ in
                call.send(args[0].text, [.int(Int(date.timeIntervalSince1970))])
            })
        }
        libraries.implementAction("ui.pickDay") { args, call in
            guard args.count >= 3, let context = account(call), let view = call.origin as? LoomView, let win = view.window as? HandlerWindow, !LoomPopovers.has(in: win), let location = view.popoverLocation(args[1].text) else { return }
            let now = Date().timeIntervalSince1970, limit = args.count > 3 ? args[3].asFiniteDouble.flatMap { Value.double(now + $0 * 86400).asInt }.map(Value.int) : nil
            guard let controller = LoomScreens.controller("calendar.picker", context: context, state: ["initialDate": .int(args[2].asInt ?? Int(now)), "onlyFuture": true, "limitDate": limit ?? .null], onResult: { if location() != nil { call.send(args[0].text, [$0]) } }) as? LoomScreenHost else { return }
            controller.analyticsContext = LoomScreenController.owner(of: view)?.hostModal?.analyticsContext ?? Analytics.shared.unresolvedContext()
            LoomPopovers.show(controller, in: view, rect: location, edge: .maxY, inset: NSMakePoint(-8, -60))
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
        libraries.implementAsync("app.copyImage") { args, call in
            let cancel = renderImage(args, call) { image in call.reply(.bool(image.map { Platform.current.pasteboard.write(fileURLs: [], images: [PlatformImage($0)]) } ?? false)) }
            call.onCancel { cancel() }
        }
        accountAction("app.shareImage") { context, args, call in
            guard args.count == 4, let window = window(call), let link = args[3].asString, link.utf8.count <= 4096 else { return }
            _ = renderImage(args, call) { image in
                guard let image, let data = Platform.current.pngData(image) else { return }
                ShareImage.present(data, link: link, context: context, window: window)
            }
        }
        libraries.implementAction("app.saveImage") { args, call in
            guard args.count == 4, let window = window(call), let fileName = args[3].asString, !fileName.isEmpty, fileName.utf8.count <= 255 else { return }
            _ = renderImage(args, call) { image in
                guard let data = image.flatMap({ Platform.current.pngData($0) }) else { return }
                FeatureFilePanelsHooks.savePanel(.data(data), as: fileName, for: window)
            }
        }
        let pages: [(String, String, LoomScreenPresentation)] = [("navigate.passcode", "settings.passcode_settings", .push), ("navigate.storage", "storage.usage", .push), ("navigate.quickSwitcher", "quick.switcher", .automatic), ("navigate.changePhone", "settings.phone.intro", .modal)]
        for (name, id, presentation) in pages { accountAction(name) { context, _, _ in LoomScreens.open(id, context: context, presentation: presentation) } }
        accountAction("navigate.addTon") { context, args, _ in
            guard let amount = args.first.flatMap({ LoomAppData.integer($0) }), amount > 0 else { return }
            LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(amount)], presentation: .modal)
        }
        accountAction("navigate.giveaway") { context, args, call in
            guard let peerId = Int64(args[0].text).map(EnginePeer.Id.init) else { return }
            let prepaidId: String? = args.count > 1 && args[1] != .null ? args[1].text : nil
            let group = args.count > 2 && args[2].isTruthy
            let prepaid: Signal<PrepaidGiveaway?, NoError> = prepaidId.map { id in
                context.engine.peers.getChannelBoostStatus(peerId: peerId) |> take(1) |> map { $0?.prepaidGiveaways.first { String($0.id) == id } }
            } ?? .single(nil)
            _ = (prepaid |> deliverOnMainQueue).startStandalone(next: { prize in
                guard prepaidId == nil || prize != nil else { return LoomAppUI.info(L.unscoped.unknownError, for: window(call) ?? context.window) }
                LoomScreens.present("boost.giveaway", context: context, native: ["peerId": peerId, "prepaid": prize as Any, "isGroup": group], window: window(call) ?? context.window)
            })
        }
        accountAction("navigate.boost") { context, args, call in
            guard let peerId = Int64(args[0].text).map(EnginePeer.Id.init) else { return }
            if args.count > 1, args[1].text == "reassign" { LoomScreens.present("boost.reassign", context: context, state: ["peer": .string(args[0].text)], window: window(call) ?? context.window); return }
            let boostSource: BoostChannelSource? = args.count > 1 ? (args[1].text.hasPrefix("reactions:") ? Int32(args[1].text.dropFirst("reactions:".count)).map(BoostChannelSource.reactions) : args[1].text.hasPrefix("noAds:") ? Int32(args[1].text.dropFirst("noAds:".count)).map(BoostChannelSource.noAds) : nil) : nil
            let features = boostSource == nil && args.count > 1 && args[1].isTruthy
            let peer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            _ = (combineLatest(peer, context.engine.peers.getChannelBoostStatus(peerId: peerId), context.engine.peers.getMyBoostStatus()) |> take(1) |> deliverOnMainQueue).startStandalone(next: { peer, status, myStatus in
                guard let peer, let status else { return LoomAppUI.info(L.unscoped.unknownError, for: window(call) ?? context.window) }
                var native: [String: Any] = ["peer": peer._asPeer(), "boosts": status, "myStatus": myStatus as Any, "onlyFeatures": features]
                if let boostSource { native["infoOnly"] = true; native["source"] = boostSource }
                LoomScreens.present("boosts.overview", context: context, native: native, window: window(call) ?? context.window)
            })
        }
        accountAction("navigate.postStats") { context, args, call in
            let parts = args[0].text.split(separator: ":").map(String.init)
            guard parts.count >= 3, let peer = Int64(parts[1]).map(EnginePeer.Id.init) else { return }
            let origin = (call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: peer)
            LoomScreens.open("statistics.message", context: context, state: ["peerId": .string(parts[1]), "postId": args[0], "isStory": .bool(parts[0] == "story")], native: ["analyticsContext": origin], presentation: .push)
        }
        accountAction("navigate.forward") { context, args, call in
            let parts = args.first?.text.split(separator: ":").map(String.init) ?? []
            guard parts.count >= 3, let peer = Int64(parts[1]).map(EnginePeer.Id.init) else { return }
            let origin = (call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: peer)
            let lifetime = origin.beginPresentation()
            defer { lifetime.end() }
            if parts[0] == "message", parts.count == 4, let namespace = Int32(parts[2]), let id = Int32(parts[3]) {
                context.pushChat(peer, focus: .init(messageId: EngineMessage.Id(peerId: peer, namespace: namespace, id: id)), analyticsContext: origin)
            } else if parts[0] == "story", parts.count == 3, let id = Int32(parts[2]) {
                ChatUIHooks.showSingleStory(context, .init(peerId: peer, id: id), nil, nil, origin)
            }
        }
        accountAction("navigate.giftStore") { context, args, call in
            guard let giftId = args.first.flatMap({ LoomAppData.integer($0) }), let window = window(call) else { return }
            _ = (context.engine.payments.cachedStarGifts() |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak window] gifts in
                guard let window, let gift = gifts?.lazy.compactMap(\.generic).first(where: { $0.id == Int64(giftId) }) else { return }
                if let modal = LoomScreens.modal("stars.marketplace", context: context, native: ["gift": gift]) { LoomScreens.present(modal, for: window) }
            })
        }
        windowAction("navigate.link") { window, args, _ in
            guard let url = URL(string: args[0].text), openableLinkSchemes.contains(url.scheme?.lowercased() ?? "") else { return }
            confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: args[0].text, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks) {
                if $0 { Platform.current.workspace.open(url) }
            }
        }
        accountAction("navigate.switchAccount") { context, args, _ in
            guard let id = args.first.flatMap({ Int64($0.text) }) else { return }
            context.sharedContext.switchToAccount(id: AccountRecordId(rawValue: id), action: nil)
        }
        accountAction("navigate.addAccount") { context, _, _ in context.sharedContext.beginNewAuth(testingEnvironment: false) }
        accountAction("account.add") { context, _, _ in context.sharedContext.beginNewAuth(testingEnvironment: Platform.current.input.currentEvent?.modifiers.contains(.command) == true) }
        accountAction("account.logout") { context, _, _ in
            _ = logoutFromAccount(id: context.account.id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
        }
        accountSource("account.canAdd") { context, _, _, update in
            let disposable = (context.sharedContext.activeAccountsWithInfo |> deliverOnMainQueue).start(next: { update(.bool(canAddAccount(count: $0.accounts.count, premium: $0.accounts.contains { $0.peer.isPremium }))) })
            return { disposable.dispose() }
        }
        libraries.implementAsync("account.logoutWarning") { _, call in
            guard let context = account(call) else { return call.reply(.null) }
            let disposable = (walletBalance(context) |> take(1) |> deliverOnMainQueue).start(next: { call.reply(.record(["balance": $0.map { .int(Int($0)) } ?? .null])) }, completed: { call.reply(.null) })
            call.onCancel { disposable.dispose() }
        }
        accountAction("navigate.mediaLimit") { context, args, _ in showPremiumLimit(context: context, type: args.first == "savedGifs" ? .savedGifs : .faveStickers) }
        accountAction("navigate.accountsLimit") { context, args, _ in showPremiumLimit(context: context, type: .accounts(args.first?.asInt ?? normalAccountsLimit)) }
        accountAction("navigate.plugins") { context, _, _ in TelegramLoomPlugins.openSettings(context) }
        accountAction("navigate.export") { context, _, _ in showFullExportModal(context: context, chatList: deferred { context.engine.loadAllChats() }) }
        accountSource("peers.get") { context, args, call, update in
            let ids = (args.first?.asList ?? []).compactMap { $0.asInt.map { EnginePeer.Id(Int64($0)) } ?? Int64($0.text).map(EnginePeer.Id.init) }
            guard !ids.isEmpty else { update(.list([])); return {} }
            let avatars = LoomPeerRecords.avatars(call, context)
            let disposable = (combineLatest(ids.map { context.engine.loomReadPeerView($0) }) |> deliverOnMainQueue).start(next: { views in
                avatars?.update(views.compactMap(peerViewMainPeer) + views.compactMap { view in (peerViewMainPeer(view) as? TelegramChannel)?.linkedMonoforumId.flatMap { view.peers[$0] } })
                update(.list(views.compactMap { LoomPeerRecords.record($0, context) }))
            })
            return { disposable.dispose() }
        }
        accountSource("account.personalChannels") { context, _, call, update in
            let avatars = LoomPeerRecords.avatars(call, context)
            let channels = combineLatest(context.engine.peers.adminedPublicChannels(scope: .forPersonalProfile), HiddenChatsContext.context(for: context.account).visibility)
                |> map { peers, visibility in peers.filter { visibility.isVisible($0.peer.id) } }
                |> mapToSignal { peers -> Signal<[(TelegramAdminedPublicChannel, EngineRawPeerView)], NoError> in
                    guard !peers.isEmpty else { return .single([]) }
                    return combineLatest(peers.map { context.engine.loomReadPeerView($0.peer.id) }) |> map { Array(zip(peers, $0)) }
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
        libraries.implementAsync("account.setPersonalChannel") { args, call in
            guard let context = account(call) else { return call.fail("failed") }
            call.waiveTimeout()
            let channel = args.first.flatMap { Int64($0.text) }.map { TelegramPersonalChannel(peerId: EnginePeer.Id($0), subscriberCount: nil, topMessageId: nil) }
            let saved = context.engine.confirmed(context.engine.accountData.updatePersonalChannel(personalChannel: channel), in: context.peerId) { _, cached in
                guard case let .known(shown)? = (cached as? CachedUserData)?.personalChannel else { return false }
                return shown?.peerId == channel?.peerId
            }
            call.onCancel((saved |> deliverOnMainQueue).start(next: { $0 ? call.reply(.null) : call.fail("failed") }).dispose)
        }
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
        libraries.implementAction("app.exportTheme") { args, _ in AppTheme.export(named: args.first?.asString) }
        libraries.implementAction("app.levelHaptic") { _, _ in Platform.current.haptics.perform(.levelChange, performanceTime: .default) }
        libraries.implement("format.currency") { args in
            guard (2 ... 3).contains(args.count), let amount = args[0].asInt else { return .null }
            return .string(formatCurrencyAmount(Int64(amount), currency: args[1].text, trimZeros: args.last == .bool(true)))
        }
        accountAction("navigate.savedChat") { context, args, _ in
            guard let threadId = args.first.flatMap({ Int64($0.text) }) else { return }
            let origin = makeThreadIdMessageId(peerId: context.peerId, threadId: threadId)
            let thread = ChatReplyThreadMessage(peerId: context.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: false, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
            if let controller = LoomScreens.controller("chat.screen", context: context, state: ["additional": .bool(true)], native: ["location": ChatLocation.thread(thread), "mode": ChatMode.thread(mode: .savedMessages(origin: origin))]) as? LoomScreenController {
                context.bindings.rootNavigation().push(controller)
            }
        }
        accountAction("navigate.businessMessage") { context, args, _ in
            guard let kind = args.first?.asString, kind == "away" || kind == "greetings" else { return }
            BusinessCustomChats.openMessage(context: context, away: kind == "away", shortcutId: args.count > 1 ? args[1].asInt.flatMap(Int32.init(exactly:)) : nil)
        }
        accountAction("widgetHiddenSpace.hideChats") { context, _, _ in HiddenChatsEntry.shared.addChats?(context.account) }
        accountAction("widgetHiddenSpace.leave") { context, _, _ in HiddenChatsEntry.shared.leave?(context.account) }
        libraries.implementAction("ui.popover") { args, call in
            guard args.count == 3, args[1].text == "sticker", let view = call.origin as? LoomView, let context = account(call), let screen = LoomScreenController.owner(of: view), let location = view.popoverLocation(args[0].text) else { return }
            let key = "ui.popover.sticker"
            guard let picker = screen.hostObject(key) ?? (LoomScreens.controller("entertainment.stickers", context: context, state: ["mode": "intro"]) as? LoomScreenController), picker.popover?.isActive != true else { return }
            _ = screen.hostObject(key) { picker }
            picker.onResult = { [weak screen, weak picker] result in
                if let screen, location() != nil, case let .record(record) = result, let file = picker?.stickerFiles.file(record["file"]?.text ?? "") {
                    call.send(args[2].text, [.string(screen.stickerFiles.register(file))])
                }
            }
            LoomPopovers.show(picker, in: view, rect: location, edge: .maxY, isStatic: true)
        }
        libraries.implementAction("ui.showAdMenu") { _, call in (call.host() as SponsoredAdMenu?)?.show(call) }
        accountAction("navigate.businessLink") { context, args, _ in
            guard let url = args.first?.asString, !url.isEmpty, url.utf8.count <= 256 else { return }
            BusinessLinkChats.open(context: context, url: url)
        }
        accountAction("navigate.quickReply") { context, args, _ in
            guard let shortcut = args.first?.asString, BusinessCustomChats.acceptsQuickReplyShortcut(shortcut) else { return }
            BusinessCustomChats.openQuickReply(context: context, shortcut: shortcut, id: args.count > 1 ? args[1].asInt.flatMap(Int32.init(exactly:)) : nil)
        }
        accountAction("navigate.upgradedChat") { context, args, call in
            guard args.count == 2, let screen = call.ownerScreen, let navigation = screen.navigationController, let id = Int64(args[0].text),
                  let page = LoomScreens.controller(args[1].text, context: context, state: ["peerId": args[0]], trust: screen.trust) as? LoomScreenHost else { return }
            let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(EnginePeer.Id(id).toInt64()))]) as! LoomScreenController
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
        accountAction("navigate.savedPreview") { context, args, _ in
            guard !context.isFrozen, let id = args.first.flatMap({ Int64($0.text) }) else { return }
            ChatListRowItem.previewSavedChat(peerId: context.peerId, threadId: id, context: context)
        }
        accountAction("navigate.savedWindow") { context, _, _ in
            if !context.isFrozen { AppActions.perform(.chatListOpenPeerInNewWindow, context, context.peerId) }
        }
        accountAction("navigate.invite") { context, args, call in
            guard let hash = args.first?.asString, !hash.isEmpty, hash.utf8.count <= 256 else { return }
            weak var target = window(call)
            execute(inapp: .route(.joinchat(link: "", hash), context, open: { peerId, _, _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    context.pushChat(peerId)
                    if let target { LoomModals.closeAll(in: target) }
                }
            }))
        }
        accountAction("navigate.giftCode") { context, args, _ in
            guard let slug = args.first?.asString, !slug.isEmpty, slug.utf8.count <= 256 else { return }
            execute(inapp: .route(.gift(link: "", slug: slug), context))
        }
        accountAction("navigate.pushChat") { context, args, call in
            guard args.count == 2, let raw = Int64(args[0].text), (0..<(1 << 59)).contains(raw) else { return }
            let peer = EnginePeer.Id(raw), switcher = call.ownerScreen?.screenId == "quick.switcher", animated = !switcher || context.layout == .single
            let link = context.username(inLink: args[1].text, peerId: peer)
            let message = link?.postId.map { EngineMessage.Id(peerId: peer, namespace: Namespaces.Message.Cloud, id: $0) }
            context.openChat(.peer(peer), focus: .init(messageId: message), additional: !switcher, animated: animated, style: animated ? nil : ViewControllerStyle.none)
        }
        accountAction("navigate.openTopic") { context, args, _ in
            guard args.count == 2, let raw = Int64(args[0].text), (0..<(1 << 59)).contains(raw), let thread = Int64(args[1].text) else { return }
            _ = ForumUI.openTopic(thread, peerId: EnginePeer.Id(raw), context: context, animated: true)
        }
        libraries.implementAction("navigate.external") { args, _ in execute(inapp: .external(link: args[0].text, false)) }
        accountAction("navigate.username") { context, args, _ in
            guard !args[0].text.isEmpty else { return }
            _ = (namedPeer(args[0].text, context: context) |> deliverOnMainQueue).start(next: { peer in
                if let peer { context.pushChat(peer.id) } else { LoomAppUI.info(L.alert.userDoesntExists, for: context.window) }
            })
        }
        func communityAction(_ name: String, _ body: @escaping (CommunityDialogs, [Value], LoomCall) -> Void) {
            libraries.implementAction(name) { args, call in if let dialogs: CommunityDialogs = call.host() { body(dialogs, args, call) } }
        }
        communityAction("navigate.communityRequests") { dialogs, _, _ in dialogs.openRequests() }
        communityAction("navigate.editCommunity") { dialogs, _, _ in dialogs.edit() }
        communityAction("ui.pickCommunityChat") { dialogs, args, call in dialogs.pick(args[0].text, call) }
        communityAction("navigate.addCommunityChat") { dialogs, args, _ in if let peer = communityPeer(args) { dialogs.add(peer) } }
        accountAction("navigate.communityForum") { context, args, _ in
            if let peer = communityPeer(args) { ForumUI.open(peer, addition: false, context: context, fullWidth: true) }
        }
        communityAction("navigate.communityChat") { dialogs, args, _ in
            guard let peer = communityPeer(args) else { return }
            let message = args.count >= 3 ? Int32(args[1].text).flatMap { id in
                Int32(args[2].text).map { EngineMessage.Id(peerId: peer, namespace: $0, id: id) }
            } : nil
            dialogs.open(peer, message: message, thread: args.count == 4 ? Int64(args[3].text) : nil)
        }
        communityAction("navigate.taggedMessages") { dialogs, args, _ in dialogs.showTagged(args[0].text, mine: args[1].isTruthy) }
        for (name, search) in [("ui.communityChatMenu", false), ("ui.communitySearchMenu", true)] {
            communityAction(name) { dialogs, args, call in if let peer = communityPeer(args) { dialogs.menu(peer, search: search, call: call) } }
        }
        communityAction("ui.rowMenuPick") { dialogs, args, _ in dialogs.select(args[0], hover: false) }
        communityAction("ui.rowMenuHover") { dialogs, args, _ in dialogs.select(args[0], hover: true) }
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
        libraries.implementAsync("ui.pickChats") { args, call in
            guard args.count == 1, case let .record(options) = args[0] else { return call.reply(.null) }
            func strings(_ key: String) -> [String] { (options[key]?.asList ?? []).prefix(500).compactMap(\.asString) }
            let kinds = strings("kinds"), single = options["single"] == .bool(true)
            guard let context = account(call), !kinds.isEmpty else { return call.reply(.null) }
            call.waiveTimeout()
            var excluded = Set((options["exclude"]?.asList ?? []).compactMap { Int64($0.text).map(EnginePeer.Id.init) })
            if options["excludeSelf"] == .bool(true) { excluded.insert(context.peerId) }
            let selected = Set(strings("selected").compactMap { BusinessChatPicker.category($0)?.peer.id ?? Int64($0).map(EnginePeer.Id.init) })
            let items = strings("categories").compactMap { BusinessChatPicker.category($0).map { ShareAdditionItem(peer: $0.peer, status: "") } }
            let additional = items.isEmpty ? nil : ShareAdditionItems(items: items, topSeparator: options["categoriesTitle"]?.text ?? "", bottomSeparator: options["chatsTitle"]?.text ?? "")
            let limit = single ? nil : min(max(options["limit"]?.asInt ?? 100, 1), 500)
            let contacts: Signal<Set<EnginePeer.Id>?, NoError> = options["status"] == .string("contact")
                ? context.engine.data.get(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false)) |> map { Set($0.peers.map(\.id)) }
                : .single(nil)
            let disposable = (contacts |> take(1) |> deliverOnMainQueue).start(next: { ids in
                let share = ChatSelection(context, .chats(kinds, canWrite: options["canWrite"] == .bool(true)), excluded: excluded, selected: selected, additional: additional, limit: limit, limitText: options["limitText"]?.text ?? "", single: single, contacts: ids) { peers, _ in
                    call.reply(.list(peers.map { .string(BusinessChatPicker.names[$0] ?? String($0.toInt64())) }))
                    return .complete()
                }
                guard let modal = LoomScreens.modal("share.modal", context: context, native: ["share": share, "completion": { (success: Bool) in if !success { call.reply(.null) } }]) else { return call.reply(.null) }
                LoomScreens.present(modal, for: context.window)
            })
            call.onCancel { disposable.dispose() }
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
        libraries.implementAction("navigate.createChannel") { _, call in account(call)?.composeCreateChannel() }
        libraries.implementSource("media.audio") { args, call, update in
            guard let shared = account(call)?.sharedContext as? AppShared else { return {} }
            guard args.first?.isTruthy != false else { update(.record(LoomAudioObserver.record(nil))); return {} }
            let observer = LoomAudioObserver(update)
            let disposable = (shared.inlineAudioController |> deliverOnMainQueue).start(next: { observer.attach($0) })
            return { disposable.dispose(); observer.attach(nil) }
        }
        accountAction("media.playOrPause") { context, args, call in
            guard let key = args.first?.text else { return }
            if let id = LoomAudioObserver.messageId(key), let controller = (context.sharedContext as? AppShared)?.getAudioPlayer(), controller.playOrPause(id) { return }
            call.send("audioNotQueued", [.string(key)])
        }
        accountAction("ui.pickStatusEmoji") { context, args, call in
            guard args.count == 2, let view = call.origin as? LoomView, let location = view.popoverLocation(args[1].text) else { return }
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: LoomScreenController.owner(of: view)?.analyticsContext ?? Analytics.shared.unresolvedContext())
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            guard let picker = AppEmojiPicker(context, mode: .status, ignorePremium: true, glassSurface: true, analyticsScreen: .appEmojiPicker, analyticsContext: origin, sendAnimatedEmoji: { sticker, _, _, _, _ in
                let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
                let presentation = current.beginPresentation()
                defer { presentation.end() }
                if location() != nil { call.send(args[0].text, [.string(String(sticker.file.fileId.id))]) }
                LoomPopovers.closeAll(in: context.window)
            }) else { return }
            LoomPopovers.show(picker.controller, in: view, rect: location)
        }
        accountAction("ui.insertEmoji") { context, args, call in
            guard args.count == 2, let view = call.origin as? LoomView, let location = view.popoverLocation(args[1].text),
                  let input = LoomRichInputControl.find(in: view, id: args[0].text) else { return }
            guard let picker = AppEmojiPicker(context, ignorePremium: true, analyticsScreen: .appEmojiPicker, sendEmoji: { [weak input] text, _ in
                if location() != nil { input?.insert(.init(string: text)) }
            }, sendAnimatedEmoji: { [weak input] sticker, _, _, _, _ in
                let file = sticker.file._parse()
                if location() != nil { input?.insert(.animated(file, text: file.customEmojiText ?? file.stickerText ?? clown)) }
            }) else { return }
            LoomPopovers.show(picker.controller, in: view, rect: location)
        }
        accountAction("ui.confirmGiftSale") { context, args, call in
            guard args.count == 3, let amount = args[1].asInt, amount > 0, args[2] == "stars" || args[2] == "ton",
                  let sale: GiftSaleRequest = call.ownerScreen?.hostObject("giftSale"), let confirmation = sale.confirmation else { return }
            let price = CurrencyAmount(amount: .init(value: Int64(amount), nanos: 0), currency: args[2] == "ton" ? .ton : .stars)
            showModalAlert(for: window(call) ?? context.window, data: confirmation(price), completion: { _ in call.send(args[0].text, [args[1], args[2]]) })
        }
        accountAction("navigate.support") { context, _, _ in
            _ = pendingToast(context.engine.peers.supportPeerId() |> take(1), for: context.window).start(next: { peerId in
                if let peerId { context.pushChat(peerId) } else { LoomAppUI.info(L.unscoped.unknownError, for: context.window) }
            })
        }
        accountAction("navigate.editSavedTag") { context, args, call in
            guard args.count >= 2, let reaction = LoomAppDataAccountBackend.reaction(args[0]), let window = window(call) else { return }
            ChatNavigationHooks.showEditTagLabelObserved(context, reaction, args[1].text, analyticsContext: call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext(), entry: args.count > 2 && args[2].text == "searchTagMenu" ? .searchTagMenu : nil) { LoomScreens.present($0, for: window) }
        }
        libraries.implementAction("navigate.topUpInvoice") { _, call in (call.ownerScreen?.hostObject("starInvoice") as StarInvoice?)?.topUp(call) }
        accountAction("navigate.buyStars") { context, args, call in
            guard let window = window(call) else { return }
            let amount = args.first.flatMap { LoomAppData.integer($0) }.flatMap { $0 > 0 ? Int64($0) : nil }
            if let amount, let target: PaidReactionTarget = call.ownerScreen?.hostObject("paidReaction"), let peer = target.peer {
                return context.showStars(.purchase(peer, amount), in: window)
            }
            context.showStars(.buy(amount: amount), in: window)
        }
        libraries.implementAsync("navigate.giftAuction") { args, call in
            guard let context = account(call), let giftId = args.first.flatMap({ LoomAppData.integer($0) }) else { return call.fail(.string("failed")) }
            let peerId = args.count > 1 ? Int64(args[1].text).map(EnginePeer.Id.init) : nil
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
        accountAction("navigate.craftModels") { _, _, call in (call.ownerScreen?.hostObject("page") as GiftCraftMedia?)?.models(call) }
        accountAction("navigate.craftPicker") { _, args, call in
            guard let slot = args[0].asInt, let ids = args[1].asList, ids.count <= 4, let media: GiftCraftMedia = call.ownerScreen?.hostObject("page") else { return }
            media.pick(slot, ids.map(\.text), args[2].isTruthy, call)
        }
        accountAction("navigate.giftItem") { _, args, call in
            if args[0] == "marketplace", args[1] == "", let order: GiftOrder = call.ownerScreen?.hostObject("giftOrder") { return order.marketplace(call) }
            (call.ownerScreen?.hostObject("giftCatalog") as GiftCatalogAssets?)?.open(args[0].text, id: args[1].text, call: call)
        }
        accountAction("navigate.chat") { context, args, call in
            guard let id = args.first.flatMap(EnginePeer.Id.init(loomArgument:)) else { return }
            let restore = { [send = call.send] in send("restoreChatSelection", [id.loomValue]) }
            confirmLockdownChatNavigation(context: context, peerId: id, cancelled: restore) {
                if let owner = AppActions.perform(.featureExternalContext, context, id) ?? nil, owner !== context { restore() }
                else { context.bindings.rootNavigation().restoreOnRefusal(restore) }
                context.openChat(.peer(id), cancelled: restore)
            }
        }
        libraries.implementAsync("navigate.lockdownMessage") { args, call in
            guard let context = account(call), let peer = Int64(args[0].text), let id = args[1].asInt else { return call.reply(.bool(false)) }
            let messageId = EngineMessage.Id(peerId: EnginePeer.Id(peer), namespace: Namespaces.Message.Cloud, id: Int32(clamping: id))
            context.pushChat(messageId.peerId, focus: .init(messageId: messageId), beforePush: { call.reply(.bool(true)) })
        }
    }
}

public enum LoomPeerRecords {
    public static func marks(_ peer: EngineRawPeer) -> (badge: Value, mark: Value, markWidth: Value, leftMark: Value, trust: Value) {
        let id = String(peer.id.toInt64()), emoji = peer.emojiStatus != nil && !peer.isScam && !peer.isFake
        return (.string(emoji ? "" : PremiumStatusControl.badge(peer)?.icon ?? ""), .string(emoji ? "peerStatus:\(id)" : ""),
                .int(emoji ? Int(PremiumStatusControl.controlSize(peer, false, left: false)?.width ?? 16) : 16),
                .string(PremiumStatusControl.hasControl(peer, left: true) ? "peerStatus:\(id):left" : ""),
                .string(PremiumStatusControl.accessibilityTrustLabel(peer) ?? ""))
    }

    public static func avatars(_ call: LoomCall, _ context: any AppAccountContext) -> (any LoomPeerAvatarSource)? {
        if let screen = call.ownerScreen, screen.media == nil { screen.media = context.loomMedia }
        return LoomPeerAvatars.source(call, account: context.account)
    }

    public static func record(_ view: EngineRawPeerView, _ context: any AppAccountContext) -> Value? {
        guard let peer = peerViewMainPeer(view) else { return nil }
        var online = false
        if let user = peer as? TelegramUser, user.botInfo == nil, let presence = view.peerPresences[peer.id] as? TelegramUserPresence {
            online = userPresenceText(presence, timeDifference: context.timeDifference, relativeTo: Int32(Date().timeIntervalSince1970)).1
        }
        let m = marks(peer)
        let monoforumMain = (peer as? TelegramChannel)?.linkedMonoforumId.flatMap { view.peers[$0] }
        return shape.make([
            .string(LoomPeerAvatars.name(peer.id)),
            m.badge,
            .bool(peer.isBot),
            .bool(peer.isChannel),
            .bool(peer.isCommunity),
            .bool(peer.isFake),
            .bool(peer.isGroup || peer.isSupergroup),
            .bool(peer.debugDisplayTitle.isEmpty == false),
            .string(String(peer.id.toInt64())),
            m.leftMark,
            m.mark,
            m.markWidth,
            .bool(peer.isMonoForum),
            .int(Int(peer.sendPaidMessageStars?.value ?? 0)),
            .bool(peer.isPremium),
            .bool(peer.isScam),
            .string(stringStatus(for: view, context: context).status),
            .string(online ? "accent" : "secondary"),
            .string(peer.isMonoForum ? (monoforumMain?.displayTitle ?? peer.displayTitle) : peer.displayTitle),
            m.trust,
            .bool(peer is TelegramUser),
            .string(peer.addressName ?? ""),
            .bool(peer.isVerified),
        ])
    }

    private static let shape = LoomShape.builder(["avatar", "badge", "bot", "channel", "community", "fake", "group", "hasTitle", "id", "leftMark", "mark", "markWidth", "monoforum", "paidStars", "premium", "scam", "status", "statusColor", "title", "trust", "user", "username", "verified"])
}

private func communityPeer(_ args: [Value]) -> EnginePeer.Id? {
    guard let id = args.first.flatMap({ Int64($0.text) }), (0..<(1 << 59)).contains(id) else { return nil }
    return EnginePeer.Id(id)
}
