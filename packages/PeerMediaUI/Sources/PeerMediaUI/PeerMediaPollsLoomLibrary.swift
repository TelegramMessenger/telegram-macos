import AppAnalytics
import ChatHistoryModel
import ChatUI
import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum PeerMediaPollsLoomLibrary {
    static func make<Context: AccountContextProtocol>(context: Context, peerId: PeerId, isEmbeddedInProfile: Bool, profileTheme: Signal<PeerMediaProfileColors?, NoError>, analyticsContext: AnalyticsContext?) -> (libraries: LoomLibraries, media: LoomNativeControlFactory, measure: LoomNativeControlMeasure) {
        let polls = PeerMediaPolls(context: context, peerId: peerId, isEmbeddedInProfile: isEmbeddedInProfile, profileTheme: profileTheme, analyticsContext: analyticsContext)
        let libraries = LoomLibraries([LoomTelegramLibraries.peerMediaPolls])
        libraries.implementSource("peerMediaPolls.state") { _, call, update in
            polls.subscribe(call: call, update: update)
        }
        libraries.implementAction("peerMediaPolls.page") { args, _ in
            if let direction = PeerMediaHistoryDirection(rawValue: args[0].text) {
                polls.schedulePage(direction)
            }
        }
        libraries.implementAction("peerMediaPolls.vote") { args, call in
            guard let id = args[0].asInt, let options = PeerMediaHistorySupport.decodePollOptions(args[1]) else { return }
            polls.vote(row: id, options: options, submit: args[2].isTruthy, call: call)
        }
        libraries.implementAction("peerMediaPolls.close") { args, _ in
            if let row = args[0].asInt { polls.close(row: row) }
        }
        libraries.implementAction("peerMediaPolls.reveal") { args, _ in
            if let row = args[0].asInt { polls.reveal(row: row) }
        }
        return (libraries, polls.rows.media, polls.rows.measure)
    }

    static func record(loading: Bool, wallpaper: Bool, rows: [Value]) -> Value {
        PeerMediaHistorySupport.record(loading: loading, wallpaper: wallpaper, rows: rows)
    }
}

private final class PeerMediaPolls {
    private static let rowIdPrefix = "polls_entry_"

    private struct Page {
        let view: MessageHistoryView
        let initialData: ChatHistoryCombinedInitialData
    }

    private let context: any AccountContextProtocol
    private let peerId: PeerId
    private let isEmbeddedInProfile: Bool
    private let profileTheme: Signal<PeerMediaProfileColors?, NoError>
    private let analyticsContext: AnalyticsContext
    private var appearance: Appearance
    private let location = Promise<ChatHistoryLocation>()
    private var currentLocation: ChatHistoryLocation
    private let locationContext = Atomic<ChatLocationContextHolder?>(value: nil)
    private let requests = DisposableDict<MessageId>()
    private var currentPage: Page?
    private var waitingForPage = false
    private var answers: [MessageId: ChatPollStateData] = [:]
    private var voting = Set<MessageId>()
    private var voteFeedback: [MessageId: Set<Data>] = [:]
    private var revealed = Set<MessageId>()
    private var entries: [(id: Int, entry: ChatHistoryEntry)] = []
    private var update: ((Value) -> Void)?
    private var lastScrollY: CGFloat = 0
    private var restoringScroll = false
    private var selectText: ChatSelectText?
    let rows: LoomChatRows

    init<Context: AccountContextProtocol>(context: Context, peerId: PeerId, isEmbeddedInProfile: Bool, profileTheme: Signal<PeerMediaProfileColors?, NoError>, analyticsContext: AnalyticsContext?) {
        self.context = context
        self.peerId = peerId
        self.isEmbeddedInProfile = isEmbeddedInProfile
        self.profileTheme = profileTheme
        self.appearance = sharedMediaAppearance(appAppearance, isEmbeddedInProfile: isEmbeddedInProfile, profileTheme: nil)
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        self.analyticsContext = origin
        let initialLocation = PeerMediaHistorySupport.latestLocation
        self.currentLocation = initialLocation
        let interaction = ChatInteraction(chatLocation: .peer(peerId), context: context)
        interaction.inheritedAnalyticsContext = origin
        self.rows = LoomChatRows(interaction: interaction)
        location.set(.single(initialLocation))
        PeerMediaHistorySupport.installNavigation(on: interaction, context: context, origin: origin)
    }

    deinit {
        requests.dispose()
        rows.interaction.clean()
    }

    func subscribe(call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        self.update = update
        let view = call.origin as? LoomView
        rows.view = view
        let screen = view.flatMap { LoomScreenController.owner(of: $0) }
        screen?.analyticsContext = analyticsContext
        screen?.onScroll = { [weak self] y, height in
            guard let self else { return }
            let previousY = self.lastScrollY
            self.lastScrollY = y
            if !self.restoringScroll, y < previousY, y <= height {
                call.send("pollsScrollTop", [])
            }
        }

        let interaction = rows.interaction
        let window = (view?.window as? Window) ?? context.window
        let selectText = ChatSelectText(source: rows)
        selectText.initializeHandlers(for: window, chatInteraction: interaction)
        self.selectText = selectText
        interaction.vote = { [weak self] id, options, submit in
            guard let row = self?.row(for: id) else { return }
            call.send("pollsVote", [.int(row), .list(options.map { .string($0.base64EncodedString()) }), .bool(submit)])
        }
        interaction.closePoll = { [weak self] id in
            if let row = self?.row(for: id) { call.send("pollsClose", [.int(row)]) }
        }
        interaction.revealMedia = { [weak self] message in
            if let row = self?.row(for: message.id) { call.send("pollsReveal", [.int(row)]) }
        }

        let chatLocation: ChatLocation = .peer(peerId)
        let history = location.get() |> mapToSignal { [context, locationContext] location in
            chatHistoryViewForLocation(location, context: context, chatLocation: chatLocation, fixedCombinedReadStates: { nil }, tag: .tag(.polls), chatLocationContextHolder: locationContext)
        }
        let disposables = DisposableSet()
        disposables.add((combineLatest(appearanceSignal, profileTheme) |> deliverOnMainQueue).start(next: { [weak self] appearance, profileTheme in
            guard let self else { return }
            self.appearance = sharedMediaAppearance(appearance, isEmbeddedInProfile: self.isEmbeddedInProfile, profileTheme: profileTheme)
            self.publish()
        }))
        disposables.add((getPeerView(peerId: peerId, postbox: context.account.postbox) |> deliverOnMainQueue).start(next: { [weak interaction] peer in
            interaction?.update { $0.updatedMainPeer(peer) }
        }))
        disposables.add((history |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, case let .HistoryView(view, _, _, initialData) = result,
                  !view.isLoading || !view.entries.isEmpty else { return }
            let anchor = self.waitingForPage ? self.visibleAnchor(.newer) : nil
            self.waitingForPage = false
            self.currentPage = Page(view: view, initialData: initialData)
            self.restoringScroll = anchor != nil
            self.publish()
            if let anchor { self.restore(anchor) }
            self.restoringScroll = false
        }))
        publish()
        return { [weak self, weak screen, weak window] in
            disposables.dispose()
            if let window { self?.selectText?.removeHandlers(for: window) }
            self?.selectText = nil
            self?.update = nil
            self?.rows.view = nil
            self?.rows.interaction.vote = { _, _, _ in }
            self?.rows.interaction.closePoll = { _ in }
            self?.rows.interaction.revealMedia = { _ in }
            screen?.onScroll = nil
        }
    }

    private func publish() {
        guard let update else { return }
        let presentation = appearance.presentation
        let chatEntries: [ChatHistoryEntry]
        if let page = currentPage {
            chatEntries = messageEntries(page.view.entries, renderType: presentation.bubbled ? .bubble : .list, pollAnswersLoading: answers, groupingPhotos: false, chatTheme: presentation, mediaRevealed: revealed, automaticDownload: page.initialData.autodownloadSettings, accountPeerId: context.peerId, contentConfig: context.contentConfig).reversed()
        } else {
            chatEntries = []
        }
        let ids = rows.update(chatEntries)
        entries = zip(ids, chatEntries).compactMap { id, entry in id.asInt.map { ($0, entry) } }
        update(PeerMediaPollsLoomLibrary.record(loading: currentPage == nil, wallpaper: !isEmbeddedInProfile && presentation.bubbled, rows: ids))
        PeerMediaHistorySupport.deliverPendingVoteFeedback(entries: chatEntries, pending: &voteFeedback, interaction: rows.interaction)
    }

    private func row(for messageId: MessageId) -> Int? {
        entries.first { $0.entry.message?.id == messageId }?.id
    }

    private func message(in row: Int) -> Message? {
        entries.first { $0.id == row }?.entry.message
    }

    private func visibleAnchor(_ direction: PeerMediaHistoryDirection) -> PeerMediaScrollAnchor? {
        PeerMediaHistorySupport.visibleAnchor(in: rows.view, entries: entries, rowIdPrefix: Self.rowIdPrefix, direction: direction) { $0.message != nil }
    }

    private func restore(_ anchor: PeerMediaScrollAnchor) {
        PeerMediaHistorySupport.restoreAnchor(anchor, in: rows.view, rowIdPrefix: Self.rowIdPrefix)
    }

    func schedulePage(_ direction: PeerMediaHistoryDirection) {
        guard !restoringScroll else { return }
        DispatchQueue.main.async { [weak self] in self?.page(direction) }
    }

    private func page(_ direction: PeerMediaHistoryDirection) {
        guard !waitingForPage, !restoringScroll, let history = currentPage?.view else { return }
        guard let next = PeerMediaHistorySupport.nextLocation(
            direction: direction,
            laterId: history.laterId,
            earlierId: history.earlierId,
            holeLater: history.holeLater,
            anchorIndex: history.anchorIndex,
            currentLocation: currentLocation,
            anchorMessageIndex: {
                guard let anchor = self.visibleAnchor(direction),
                      let entry = self.entries.first(where: { $0.id == anchor.row })?.entry else { return nil }
                return entry.index
            }
        ) else { return }
        currentLocation = next
        waitingForPage = true
        location.set(.single(next))
    }

    func vote(row: Int, options: [Data], submit: Bool, call: LoomCall) {
        guard let message = message(in: row), let poll = message.media.first(where: { $0 is TelegramMediaPoll }) as? TelegramMediaPoll,
              options.allSatisfy({ option in poll.options.contains { $0.opaqueIdentifier == option } }),
              !voting.contains(message.id) else { return }
        let id = message.id
        answers[id] = ChatPollStateData(identifiers: options, isLoading: submit && !options.isEmpty)
        if submit {
            voting.insert(id)
            voteFeedback[id] = nil
        }
        publish()
        guard submit else { return }

        let request = context.engine.messages.requestMessageSelectPollOption(messageId: id, opaqueIdentifiers: options) |> deliverOnMainQueue
        let signal = options.isEmpty ? showModalProgress(signal: request, for: context.window) : request
        requests.set(signal.start(next: { [weak self] result in
            guard let self else { return }
            if let result { self.voteFeedback[id] = PeerMediaHistorySupport.selectedPollOptions(in: result) }
            self.finishVote(id)
        }, error: { [weak self] _ in
            self?.finishVote(id)
            call.send("pollsVoteFailed", [])
        }, completed: { [weak self] in
            if self?.voting.contains(id) == true { self?.finishVote(id) }
        }), forKey: id)
    }

    private func finishVote(_ id: MessageId) {
        voting.remove(id)
        answers[id] = nil
        publish()
    }

    func close(row: Int) {
        guard let id = message(in: row)?.id, !voting.contains(id) else { return }
        requests.set(context.engine.messages.requestClosePoll(messageId: id).start(), forKey: id)
    }

    func reveal(row: Int) {
        guard let id = message(in: row)?.id, revealed.insert(id).inserted else { return }
        publish()
    }
}
