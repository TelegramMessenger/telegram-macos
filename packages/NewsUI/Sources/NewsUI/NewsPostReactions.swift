import Foundation
import InputDataUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import PlatformServices

struct NewsPostReactionChip: Equatable {
    let id: String
    let reaction: MessageReaction.Reaction
    let count: String
    let chosen: Bool
    let width: CGFloat

    static func id(_ reaction: MessageReaction.Reaction) -> String {
        switch reaction {
        case let .builtin(emoji):
            return "b:" + emoji
        case let .custom(fileId):
            return "c:\(fileId)"
        case .stars:
            return "s"
        }
    }

    static func reaction(_ id: String) -> MessageReaction.Reaction? {
        if id.hasPrefix("b:") {
            return .builtin(String(id.dropFirst(2)))
        }
        if id.hasPrefix("c:"), let fileId = Int64(id.dropFirst(2)) {
            return .custom(fileId)
        }
        return nil
    }
}

enum NewsPostStars {
    static let send = "stars:send"
    static let sheet = "stars:sheet"

    static func handles(_ action: String) -> Bool {
        action == send || action == sheet
    }

    static func perform(_ action: String, context: any AccountContextProtocol, messageId: EngineMessage.Id, sent: @escaping () -> Void) {
        if action == sheet {
            _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId)) |> deliverOnMainQueue).startStandalone(next: { message in
                guard let message else { return }
                LoomScreens.present("stars.reaction", context: context, native: ["message": message])
            })
        } else {
            Platform.current.haptics.perform(.alignment, performanceTime: .default)
            sendNewsStarsReaction(context: context, messageId: messageId, sent: sent)
        }
    }
}

private func sendNewsStarsReaction(context: any AccountContextProtocol, messageId: EngineMessage.Id, sent: @escaping () -> Void) {
    let stars: (EngineMessage?) -> Int32 = { message in
        message?._asMessage().effectiveReactions(isTags: false)?.first(where: { $0.value == .stars })?.count ?? 0
    }
    let item = TelegramEngine.EngineData.Item.Messages.Message(id: messageId)
    _ = (context.engine.data.get(item) |> deliverOnMainQueue).startStandalone(next: { message in
        let before = stars(message)
        context.reactions.sendStarsReaction(messageId, count: 1)
        let counts: Signal<Int32, NoError> = context.engine.data.subscribe(item) |> map { stars($0) }
        let raised: Signal<Int32, NoError> = counts |> filter { $0 > before } |> take(1) |> timeout(3.0, queue: .mainQueue(), alternate: .complete())
        _ = (raised |> deliverOnMainQueue).startStandalone(next: { _ in
            sent()
        })
    })
}

struct NewsPostReactionsLayout: Equatable {
    static let iconSize: CGFloat = 20
    static let insetLeading: CGFloat = 9
    static let insetInner: CGFloat = 6
    static let insetTrailing: CGFloat = 11

    let chips: [NewsPostReactionChip]
    let height: CGFloat

    init?(message: Message, width: CGFloat) {
        guard let reactions = message.effectiveReactions(isTags: false), !reactions.isEmpty else { return nil }
        let ordered = reactions.enumerated().sorted { lhs, rhs in
            let lhsStars = lhs.element.value == .stars
            let rhsStars = rhs.element.value == .stars
            if lhsStars != rhsStars { return lhsStars }
            if lhs.element.count != rhs.element.count { return lhs.element.count > rhs.element.count }
            return lhs.offset < rhs.offset
        }.map(\.element)
        chips = ordered.map { reaction in
            let count = Int(reaction.count).prettyNumber
            let textWidth = LoomCoreTextBackend.Label(count, font: .normal(13)).layout(width: 200, lineLimit: 1, alignment: .natural)?.size.width ?? 0
            let width = NewsPostReactionsLayout.insetLeading + NewsPostReactionsLayout.iconSize + NewsPostReactionsLayout.insetInner + textWidth + NewsPostReactionsLayout.insetTrailing
            return NewsPostReactionChip(id: NewsPostReactionChip.id(reaction.value), reaction: reaction.value, count: count, chosen: reaction.isSelected, width: ceil(width))
        }
        height = NewsRowMeasurement.wrappedHeight(kind: "reactions", widths: chips.map(\.width), width: width)
    }

    static func updated(_ message: Message, toggling reaction: MessageReaction.Reaction, limit: Int) -> [UpdateMessageReaction] {
        let selected = (message.effectiveReactions(isTags: false) ?? [])
            .filter { $0.isSelected && $0.value != .stars }
            .sorted { ($0.chosenOrder ?? 0) < ($1.chosenOrder ?? 0) }
            .map(\.value)
        var values = selected
        if let index = values.firstIndex(of: reaction) {
            values.remove(at: index)
        } else {
            values.append(reaction)
            if values.count > max(1, limit) {
                values.removeFirst(values.count - max(1, limit))
            }
        }
        return values.compactMap { value in
            switch value {
            case let .builtin(emoji):
                return .builtin(emoji)
            case let .custom(fileId):
                let file = message.associatedMedia[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
                return .custom(fileId: fileId, file: file)
            case .stars:
                return nil
            }
        }
    }
}

final class NewsReactionAccessCache {
    private static var sharedAvailable: [AccountRecordId: AvailableReactions] = [:]
    private(set) static var iconFiles: [Int64: TelegramMediaFile] = [:]
    private var allowed: [EnginePeer.Id: PeerAllowedReactions] = [:]
    private var pending = Set<EnginePeer.Id>()
    private var available: AvailableReactions?
    private var loadingAvailable = false
    private let disposables = DisposableSet()
    var loaded: () -> Void = {}

    deinit {
        disposables.dispose()
    }

    func canReact(engine: TelegramEngine, peerId: EnginePeer.Id) -> Bool {
        loadAvailable(engine)
        if let value = allowed[peerId] {
            if case .empty = value { return false }
            return true
        }
        guard pending.insert(peerId).inserted else { return false }
        disposables.add((engine.data.get(TelegramEngine.EngineData.Item.Peer.AllowedReactions(id: peerId)) |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            guard let self else { return }
            self.pending.remove(peerId)
            self.allowed[peerId] = value.knownValue ?? .all
            self.loaded()
        }))
        return false
    }

    private var customFiles: [Int64: TelegramMediaFile] = [:]
    private var resolving = Set<Int64>()
    private var queuedCustom = Set<Int64>()
    private var fetchedIcons = Set<EngineMedia.Id>()

    func iconFile(_ reaction: MessageReaction.Reaction, message: Message, engine: TelegramEngine) -> TelegramMediaFile? {
        let file: TelegramMediaFile?
        switch reaction {
        case .builtin:
            file = available?.reactions.first { $0.value == reaction }?.staticIcon._parse()
        case let .custom(fileId):
            if let known = customFiles[fileId] ?? NewsReactionAccessCache.iconFiles[fileId] {
                customFiles[fileId] = known
                file = known
            } else if let attached = message.associatedMedia[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile {
                customFiles[fileId] = attached
                file = attached
            } else {
                resolve(fileId, engine: engine)
                file = nil
            }
        case .stars:
            file = nil
        }
        if let file {
            NewsReactionAccessCache.iconFiles[file.fileId.id] = file
            prefetch(file, engine: engine)
        }
        return file
    }

    private func resolve(_ fileId: Int64, engine: TelegramEngine) {
        guard !resolving.contains(fileId), queuedCustom.insert(fileId).inserted, queuedCustom.count == 1 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let ids = Array(self.queuedCustom)
            self.queuedCustom.removeAll()
            self.resolving.formUnion(ids)
            self.disposables.add((engine.stickers.resolveInlineStickers(fileIds: ids) |> deliverOnMainQueue).startStrict(next: { [weak self] files in
                guard let self else { return }
                self.resolving.subtract(ids)
                guard !files.isEmpty else { return }
                for (id, file) in files {
                    self.customFiles[id] = file
                    self.prefetch(file, engine: engine)
                }
                self.loaded()
            }))
        }
    }

    private func prefetch(_ file: TelegramMediaFile, engine: TelegramEngine) {
        guard fetchedIcons.insert(file.fileId).inserted else { return }
        let reference = FileMediaReference.standalone(media: file).resourceReference(file.resource)
        disposables.add(fetchedMediaResource(mediaBox: engine.account.postbox.mediaBox, userLocation: .other, userContentType: .sticker, reference: reference).startStrict())
    }

    func contextReactions(message: Message, peerId: EnginePeer.Id) -> [ContextReaction] {
        guard let available, let allowed = allowed[peerId] else { return [] }
        let selected = Set((message.effectiveReactions(isTags: false) ?? []).filter(\.isSelected).map(\.value))
        let enabled = available.reactions.filter(\.isEnabled)
        func builtin(_ reaction: AvailableReactions.Reaction) -> ContextReaction {
            .builtin(value: reaction.value, staticFile: reaction.staticIcon._parse(), selectFile: reaction.selectAnimation._parse(), appearFile: reaction.appearAnimation._parse(), isSelected: selected.contains(reaction.value))
        }
        switch allowed {
        case .all:
            return enabled.filter { !$0.isPremium }.map(builtin)
        case let .limited(list):
            return list.compactMap { value in
                switch value {
                case .builtin:
                    return enabled.first { $0.value == value }.map(builtin)
                case let .custom(fileId):
                    return .custom(value: value, fileId: fileId, nil, isSelected: selected.contains(value))
                case .stars:
                    return nil
                }
            }
        case .empty:
            return []
        }
    }

    private func loadAvailable(_ engine: TelegramEngine) {
        guard available == nil, !loadingAvailable else { return }
        loadingAvailable = true
        let account = engine.account.id
        if let shared = NewsReactionAccessCache.sharedAvailable[account] {
            available = shared
        }
        disposables.add((engine.stickers.availableReactions() |> take(1) |> deliverOnMainQueue).startStrict(next: { [weak self] available in
            if let available {
                NewsReactionAccessCache.sharedAvailable[account] = available
            }
            guard let self else { return }
            self.available = available
            self.loaded()
        }))
    }
}

struct NewsReactionLandingRequest {
    let chip: String
    let reaction: MessageReaction.Reaction
    let from: NSRect?
    let deadline: Double
}

extension NewsPostRowItem {
    var chosenReactions: Set<MessageReaction.Reaction> {
        Set((post.message.effectiveReactions(isTags: false) ?? []).filter(\.isSelected).map(\.value))
    }
}
