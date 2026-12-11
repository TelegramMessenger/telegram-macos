import BasicAlerts
import AudioPlayerCore
import ChatHistoryModel
import Cocoa
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum ChannelEventLogLoomLibrary {
    private enum RowID: Hashable {
        case message(Int64)
        case service(Int64)
    }

    private struct ServiceVersion: Hashable {
        let events: [Int64]
        let expanded: Bool
    }

    struct Reveals: Equatable {
        var deletions: Set<String> = []
        var media: Set<String> = []
    }

    private final class State {
        let rows: ChatEventLogRowsHandle
        let reveals = ValuePromise(Reveals(), ignoreRepeated: true)
        let filterRequest = MetaDisposable()
        var query = ""
        var requestID = 0
        var focusTargets: [Int: ChatFocusTarget] = [:]
        var audio: APController?
        var history: ChatEventLogHistoryHandle?
        var olderCursor: Int?
        var scrollsToLatestOnNext = false

        init(rows: ChatEventLogRowsHandle) {
            self.rows = rows
        }

        deinit {
            filterRequest.dispose()
        }
    }

    private static func fallbackRows() -> ChatEventLogRowsHandle {
        let media: LoomNativeControlFactory = { _, _ in nil }
        let measure: LoomNativeControlMeasure = { _, _ in nil }
        return ChatEventLogRowsHandle(setView: { _ in }, updateRows: { _, _ in [] }, media: media, measure: measure)
    }

    static func make(context: any AccountContextProtocol, peer: EnginePeer) -> (libraries: LoomLibraries, rows: ChatEventLogRowsHandle, media: LoomNativeControlFactory, state: [String: Value]) {
        let peerId = peer.id
        let isGroup = !peer._asPeer().isChannel
        let eventLog = context.engine.peers.channelAdminEventLog(peerId: peerId)
        let interaction = AppActions.perform(.chatMakeEventLogInteraction, context, (peerId, peer._asPeer())) ?? ChatEventLogInteractionHandle.fallback(context: context, peerId: peerId, peer: peer._asPeer())
        let rows = (AppActions.perform(.chatMakeEventLogRows, context, interaction) ?? nil) ?? fallbackRows()
        let state = State(rows: rows)
        if AppActions.perform(.chatIsEventLogHistoryEnabled, context, interaction) == true {
            let request = ChatEventLogHistoryRequest(interaction: interaction, insets: NSEdgeInsets(top: 74, left: 0, bottom: 60, right: 0))
            state.history = AppActions.perform(.chatMakeEventLogHistory, context, request) ?? nil
            state.history?.nearTop = { [weak state] in
                if state?.olderCursor != nil { eventLog.loadMoreEntries() }
            }
        }
        let drawn = state.history != nil
        let libraries = LoomLibraries([LoomTelegramLibraries.recentActions])


        libraries.implementSource("recentActions.history") { _, call, update in
            state.rows.setView(call.origin as? LoomView)
            interaction.executeReplymarkup = { id in
                call.send("toggleDeletion", [.string(messageKey(id))])
            }
            interaction.revealMedia = { message in
                let permission: String
                if message.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings), !context.contentConfig.sensitiveContentEnabled {
                    permission = context.contentConfig.canAdjustSensitiveContent && context.appConfiguration.getBoolValue("need_age_video_verification", orElse: false) ? "verify" : "confirm"
                } else {
                    permission = "reveal"
                }
                call.send("requestMedia", [.string(messageKey(message.id)), .string(permission)])
            }
            interaction.openInfo = { id, _, _, _ in
                call.send("openPeer", [.string(String(id.toInt64()))])
            }
            interaction.focusMessageId = { [weak state] _, target, _ in
                guard let state else { return }
                state.requestID += 1
                state.focusTargets[state.requestID] = target
                call.send("focusMessage", [.int(state.requestID)])
            }
            interaction.inlineAudioPlayer = { [weak state] controller in
                state?.audio = controller as? APController
                call.send("playAudio", [])
            }
            var presentation: TelegramPresentationTheme?
            let disposable = (combineLatest(eventLog.get(), state.reveals.get(), appearanceSignal) |> deliverOnMainQueue).start(next: { result, reveals, appearance in
                let invalidate = presentation !== appearance.presentation
                presentation = appearance.presentation
                let rows = makeRows(result.0, reveals: reveals, isGroup: isGroup, interaction: interaction, query: state.query, compact: state.history != nil)
                let ids: [Value]
                let olderCursor = result.1 && result.3 ? result.0.first.map { Int($0.stableId) } : nil
                state.olderCursor = olderCursor
                if let history = state.history {
                    if state.scrollsToLatestOnNext, result.3 {
                        state.scrollsToLatestOnNext = false
                        history.scrollToLatestOnNextUpdate()
                    }
                    history.update(rows, invalidate: invalidate)
                    ids = rows.indices.map { .int($0) }
                } else {
                    ids = state.rows.updateRows(rows, invalidate: invalidate).map(Value.int)
                }
                let status: String
                switch result.2 {
                case .initial:
                    status = "loading"
                case .generic, .load:
                    status = ids.isEmpty ? "empty" : "history"
                }
                update(model(status: status, rows: ids, olderCursor: olderCursor))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("recentActions.older") { args, call, _ in
            guard let cursor = args.first?.asInt, let view = call.origin as? LoomView else { return {} }
            DispatchQueue.main.async { [weak view, weak state] in
                guard state?.olderCursor == cursor, let scroll = view?.firstScroll(),
                      scroll.scrollOffset.y - scroll.contentInsetTop < 40 else { return }
                eventLog.loadMoreEntries()
            }
            return {}
        }
        libraries.implementAction("recentActions.request") { args, _ in
            let query = args[0].text
            let filter = selection(args[1], isChannel: !isGroup)
            state.query = query
            eventLog.setFilter(.init(query: query.isEmpty ? nil : query, events: filter.selectedFlags, adminPeerIds: filter.selectedAdmins))
        }
        libraries.implementAction("recentActions.latest") { _, call in
            if state.history != nil {
                state.scrollsToLatestOnNext = true
                return
            }
            guard let view = call.origin as? LoomView, let scroll = view.firstScroll() else { return }
            view.scroll(scroll, toOffset: scroll.maxScrollOffset, animated: false)
        }
        libraries.implementSource("recentActions.searchButton") { args, _, update in
            update(searchButton(active: args[0].isTruthy))
            return {}
        }
        libraries.implementAction("recentActions.openFilters") { args, call in
            let filter = selection(args[0], isChannel: !isGroup)
            let admins = Signal<[RenderedChannelParticipant], NoError> { subscriber in
                let (disposable, _) = context.peerChannelMemberCategoriesContextsManager.admins(peerId: peerId, updated: { members in
                    if case .loading = members.loadingState, members.list.isEmpty { return }
                    subscriber.putNext(members.list)
                })
                return disposable
            }
            let request = showModalProgress(signal: admins |> take(1) |> deliverOnMainQueue, for: context.window).start(next: { list in
                guard call.origin != nil else { return }
                if let modal = ChannelEventFilterModalController(context: context, isChannel: !isGroup, admins: list, state: filter, updated: { updated in
                    call.send("filtersApplied", [updated.loomSelection])
                }) {
                    showModal(with: modal, for: context.window)
                }
            })
            state.filterRequest.set(request)
        }
        libraries.implementAction("recentActions.showInfo") { args, _ in
            alert(for: context.window, header: args[0].text, info: args[1].text)
        }
        libraries.implementAction("recentActions.revealRows") { args, _ in
            state.reveals.set(Reveals(deletions: Set((args[0].asList ?? []).map(\.text)), media: Set((args[1].asList ?? []).map(\.text))))
        }
        libraries.implementAction("recentActions.verifyAge") { _, _ in
            LoomScreens.open(
                "account.verifyage",
                context: context,
                state: ["country": .string(context.appConfiguration.getStringValue("verify_age_country", orElse: ""))],
                presentation: .modal
            )
        }
        libraries.implementAction("recentActions.openPeer") { args, call in
            guard let id = Int64(args[0].text), let navigation = navigation(call) else { return }
            AppActions.perform(.channelAdminPushPeerInfo, context, (navigation, PeerId(id)))
        }
        libraries.implementAction("recentActions.focusMessage") { args, call in
            guard let id = args[0].asInt, let focus = state.focusTargets.removeValue(forKey: id), let navigation = navigation(call) else { return }
            pushMessage(context, peerId: peerId, focus: focus, navigation: navigation)
        }
        libraries.implementAction("recentActions.playAudio") { _, _ in
            guard let audio = state.audio else { return }
            state.audio = nil
            ChannelAdminUIHooks.shared.showInlineAudioPlayer(audio, context)
        }
        libraries.implementAction("recentActions.restoreAudio") { _, call in
            guard let audio = ChannelAdminUIHooks.shared.getAudioPlayer(context), let header = navigation(call)?.header, header.needShown else { return }
            header.view.update(with: ChannelAdminUIHooks.shared.makeInlineAudioPlayerContextObject(audio, context))
        }
        let rowsMedia = (rows.media as? LoomNativeControlFactory) ?? { _, _ in nil }
        let media: LoomNativeControlFactory = { [weak state] element, changed in
            if element.style.image == historySource, let history = state?.history {
                return HistoryControl(history)
            }
            return rowsMedia(element, changed)
        }
        var initial = initialState(peer: peer)
        initial["drawn"] = .bool(drawn)
        return (libraries, rows, media, initial)
    }

    static let historySource = "eventlog:history"

    private final class HistoryControl: LoomNativeControl {
        let view: NSView
        private let history: ChatEventLogHistoryHandle

        init(_ history: ChatEventLogHistoryHandle) {
            self.history = history
            self.view = history.view
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    static func searchButton(active: Bool) -> Value {
        .record([
            "image": .string(active ? "icon.pipClose" : "icon.chatSearch"),
            "label": .string(active ? "VoiceOver.Common.Cancel" : "VoiceOver.Common.Search"),
        ])
    }

    static func titleBar(_ screen: LoomScreenController, context: any AccountContextProtocol, peer: EnginePeer) -> TitledBarView {
        let title = peer._asPeer().displayTitle
        let bar = ChannelEventLogTitleBarView(controller: screen)
        bar.setPeer(account: context.account, peer: peer._asPeer())
        bar.set(title: title, statusKey: "Telegram.ChannelEventLogController", localize: { [weak screen] key in screen?.localize(key) ?? "" })
        bar.onQuery = { [weak screen] query in
            screen?.handle("search", [.string(query)])
        }
        bar.onCancel = { [weak screen] in
            screen?.handle("rightButton")
        }
        screen.observe("barStatus") { [weak bar] value in
            bar?.set(title: title, statusKey: value.text, localize: { [weak screen] key in screen?.localize(key) ?? "" })
        }
        screen.observe("searching") { [weak bar] value in
            bar?.setSearching(value.isTruthy)
        }
        screen.hostedTextInputResponder = { [weak bar] in
            bar?.isSearching == true ? bar?.searchView.input : nil
        }
        return bar
    }

    static func initialState(peer: EnginePeer) -> [String: Value] {
        [
            "isGroup": .bool(!peer._asPeer().isChannel),
        ]
    }

    static func model(status: String, rows: [Value], olderCursor: Int?) -> Value {
        .record(["status": .string(status), "rows": .list(rows), "olderCursor": olderCursor.map(Value.int) ?? .null])
    }

    private static func navigation(_ call: LoomCall) -> NavigationViewController? {
        (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0)?.navigationController }
    }

    private static func pushMessage(_ context: any AccountContextProtocol, peerId: PeerId, focus: ChatFocusTarget, navigation: NavigationViewController) {
        AppActions.perform(.chatPushAdditionController, context, (navigation, peerId, focus))
    }

    private static func selection(_ value: Value, isChannel: Bool) -> ChannelEventFilterState {
        guard case let .record(record) = value else { return ChannelEventFilterState() }
        return ChannelEventFilterState(record: record, isChannel: isChannel)
    }

    private static func messageKey(_ id: MessageId) -> String {
        "\(id.peerId.toInt64()):\(id.namespace):\(id.id)"
    }

    static func makeRows(_ entries: [ChannelAdminEventLogEntry], reveals: Reveals, isGroup: Bool, interaction: ChatEventLogInteractionHandle, query: String, compact: Bool) -> [ChatEventLogRow] {
        var groups: [[ChannelAdminEventLogEntry]] = []
        var deleting: [ChannelAdminEventLogEntry] = []
        for entry in entries.reversed() {
            if case .deleteMessage = entry.event.action {
                if let first = deleting.first, first.event.peerId != entry.event.peerId {
                    groups.append(deleting)
                    deleting = []
                }
                deleting.append(entry)
            } else {
                if !deleting.isEmpty {
                    groups.append(deleting)
                    deleting = []
                }
                groups.append([entry])
            }
        }
        if !deleting.isEmpty { groups.append(deleting) }

        var rows: [ChatEventLogRow] = []
        for group in groups.reversed() {
            guard let entry = group.first, let last = group.last else { continue }
            let deletionID: MessageId?
            if case let .deleteMessage(message) = last.event.action {
                deletionID = message.id
            } else {
                deletionID = nil
            }
            let expanded = deletionID.map { reveals.deletions.contains(messageKey($0)) } ?? false
            let version = ServiceVersion(events: group.map { $0.event.id }, expanded: expanded)
            rows.append(.item(id: RowID.service(entry.event.id), version: version, make: { size in
                let item = ServiceEventLogItem(size, entry: entry, isGroup: isGroup, chatInteraction: interaction, group: group, groupRevealed: expanded, toggleGroup: {
                    if let deletionID { interaction.executeReplymarkup(deletionID) }
                })
                return compact ? item.compactItem(size) : item
            }))
            for current in group.reversed() {
                guard let message = displayMessage(current, deletionID: deletionID, count: group.count, expanded: expanded) else { continue }
                let additional = MessageEntryAdditionalData(highlightFoundText: .init(query: query, isMessage: true), eventLog: current.event, isRevealed: reveals.media.contains(messageKey(message.id)))
                let history = ChatHistoryEntry.MessageEntry(message, MessageIndex(message), true, theme.bubbled ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, additional, AutoplayMediaPreferences.defaultSettings))
                let collapsedCount = deletionID != nil && !expanded ? group.count - 1 : 0
                rows.append(.message(history, identity: RowID.message(current.event.id), revision: collapsedCount))
            }
        }
        return rows
    }

    private static func displayMessage(_ entry: ChannelAdminEventLogEntry, deletionID: MessageId?, count: Int, expanded: Bool) -> Message? {
        switch entry.event.action {
        case let .editMessage(previous, current):
            let original = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(.init(url: "", displayUrl: "", hash: 0, type: "edited", websiteName: L.channel.eventLogOriginalMessage, title: nil, text: previous.text, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: true, imageIsVideoCover: false, image: previous.media.first as? TelegramMediaImage, file: previous.media.first as? TelegramMediaFile, story: nil, attributes: [], instantPage: nil)))
            return current.withUpdatedMedia([original])
        case let .deleteMessage(message):
            guard expanded || deletionID == message.id else { return nil }
            let message = ChannelAdminUIHooks.shared.messageWithUpdatedTimestamp(message, entry.event.date)
            guard count > 1, !expanded else { return message }
            let button = ReplyMarkupButton(title: L.eventLog.serviceShowMore(count - 1), titleWhenForwarded: nil, action: .text, style: nil)
            let markup = ReplyMarkupMessageAttribute(rows: [.init(buttons: [button])], flags: [.inline], placeholder: nil)
            return message.withUpdatedReplyMarkupAttribute(markup)
        case let .sendMessage(message):
            return ChannelAdminUIHooks.shared.messageWithUpdatedTimestamp(message, entry.event.date)
        case let .updatePinned(message):
            return message.map { ChannelAdminUIHooks.shared.messageWithUpdatedTimestamp($0, entry.event.date) }
        default:
            return nil
        }
    }
}
