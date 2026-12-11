import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum SelectPeersLoomLibrary {
    struct Configuration {
        let environment: LoomUIEnvironment
        let presentation: TelegramPresentationTheme?
        let buttonTheme: (() -> ModalViewController.Theme)?
        let buttonTitle: String?
        let meta: [String: Value]
        let state: [String: Value]
        let libraries: LoomLibraries
        let images: LoomPeerAvatars
    }

    private final class DynamicImageSource: LoomImageSource {
        private var storage: [String: CGImage] = [:]
        private weak var fallback: LoomImageSource?

        init(fallback: LoomImageSource?) {
            self.fallback = fallback
        }

        func set(_ images: [String: CGImage]) {
            storage = images
        }

        func handles(_ name: String) -> Bool {
            storage[name] != nil || fallback?.handles(name) == true
        }

        func appliesTransforms(_ name: String) -> Bool {
            storage[name] == nil && fallback?.appliesTransforms(name) == true
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if let image = storage[name] {
                update(image, false)
                return nil
            }
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if let image = storage[name] {
                update(image, false)
                return nil
            }
            return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
    }

    private final class Session {
        let context: any AccountContextProtocol
        let behavior: SelectPeersBehavior
        let linkInvation: ((Int) -> Void)?
        let selectedPeerIds: Set<PeerId>
        let okTitle: String
        let preventsConcurrent: Bool
        let isNewGroup: Bool
        let confirmation: ([PeerId]) -> Signal<Bool, NoError>
        let onProceed: ([PeerId]) -> Void
        let avatars: LoomPeerAvatars
        let imageSource: DynamicImageSource

        let searchPromise = ValuePromise<SearchState>(SearchState(state: .None, request: ""), ignoreRepeated: true)
        var peersById: [PeerId: Peer] = [:]
        var actionButtons: [String: (index: Int, action: (Int) -> Void)] = [:]
        var peerRightActions: [PeerId: SelectPeerRightActions] = [:]
        var searchRevision = 0

        let confirmDisposable = MetaDisposable()
        let menuDisposable = MetaDisposable()

        init(
            context: any AccountContextProtocol,
            behavior: SelectPeersBehavior,
            linkInvation: ((Int) -> Void)?,
            selectedPeerIds: Set<PeerId>,
            okTitle: String,
            preventsConcurrent: Bool,
            isNewGroup: Bool,
            confirmation: @escaping ([PeerId]) -> Signal<Bool, NoError>,
            onProceed: @escaping ([PeerId]) -> Void,
            avatars: LoomPeerAvatars,
            imageSource: DynamicImageSource
        ) {
            self.context = context
            self.behavior = behavior
            self.linkInvation = linkInvation
            self.selectedPeerIds = selectedPeerIds
            self.okTitle = okTitle
            self.preventsConcurrent = preventsConcurrent
            self.isNewGroup = isNewGroup
            self.confirmation = confirmation
            self.onProceed = onProceed
            self.avatars = avatars
            self.imageSource = imageSource
        }

        deinit {
            confirmDisposable.dispose()
            menuDisposable.dispose()
        }

        func remember(_ peers: [Peer]) {
            for peer in peers {
                peersById[peer.id] = peer
            }
            avatars.update(peers)
        }

        func loadSelectedPeers() -> Signal<[Peer], NoError> {
            let ids = selectedPeerIds.sorted()
            guard !ids.isEmpty else { return .single([]) }
            return context.account.postbox.transaction { transaction in
                var peers: [Peer] = []
                for peerId in ids {
                    if let peer = transaction.getPeer(peerId) {
                        peers.append(peer)
                    } else if peerId.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace {
                        peers.append(TelegramFilterCategory(category: .init(rawValue: Int32(peerId.id._internalGetInt64Value()))))
                    }
                }
                return peers
            }
        }

        func initialRecord(selected: [Peer], limits: LimitsConfiguration?) -> Value {
            .record([
                "ready": .bool(true),
                "selected": .list(selected.map { peer in
                    .record([
                        "peerId": .string(String(peer.id.toInt64())),
                        "title": .string(peer.compactDisplayTitle),
                    ])
                }),
                "limit": .int(Int(behavior.limit)),
                "okTitle": .string(okTitle),
                "behaviorTitle": behavior.okTitle.map(Value.string) ?? .null,
                "preventsConcurrent": .bool(preventsConcurrent),
                "isNewGroup": .bool(isNewGroup),
                "maxGroupMembers": .int(Int(limits?.maxGroupMemberCount ?? 0)),
                "maxSupergroupMembers": .int(Int(limits?.maxSupergroupMemberCount ?? 0)),
            ])
        }

        private static let peerShape = LoomShapeBuilder([
            "actions", "avatar", "badge", "details", "enabled", "id", "isSavedMessages", "kind",
            "leftMark", "mark", "markWidth", "passLeft", "peerId", "presence", "presenceAccent",
            "selectLeft", "shortTitle", "title", "trustFlags",
        ])

        func encodeEntries(_ entries: [SelectPeerEntry], updatedSearch: Bool) -> Value {
            let sorted = entries.sorted()
            var items: [Value] = []
            var peersToUpdate: [Peer] = []
            var nextActions: [String: (index: Int, action: (Int) -> Void)] = [:]
            var nextRightActions: [PeerId: SelectPeerRightActions] = [:]
            var nextImages: [String: CGImage] = [:]
            var seenPeerIds: Set<PeerId> = []

            if updatedSearch {
                searchRevision += 1
            }

            for (offset, entry) in sorted.enumerated() {
                switch entry {
                case .search:
                    continue
                case let .requirements(attributed):
                    items.append(.record([
                        "id": .string("req:\(offset)"),
                        "kind": .string("requirements"),
                        "spans": SelectPeersLoomLibrary.attributedSpans(attributed),
                    ]))
                case let .actionButton(text, image, index, customTheme, action, close, color):
                    let entryId = "action:\(offset):\(index)"
                    let iconName = "selectPeersAction:\(entryId)"
                    nextActions[entryId] = (index, action)
                    nextImages[iconName] = SelectPeersLoomLibrary.flippedVertically(image)
                    let size = image.backingSize
                    let colorToken = color == customTheme.accentColor ? "accent" : SelectPeersLoomLibrary.hexColor(color)
                    items.append(.record([
                        "id": .string(entryId),
                        "kind": .string("actionButton"),
                        "title": .string(text),
                        "color": .string(colorToken),
                        "icon": .string(iconName),
                        "iconWidth": .double(Double(size.width)),
                        "iconHeight": .double(Double(size.height)),
                        "closes": .bool(close),
                    ]))
                case let .separator(index, _, text):
                    items.append(.record([
                        "id": .string("sep:\(offset):\(index)"),
                        "kind": .string("separator"),
                        "title": .string(text),
                    ]))
                case let .peer(peerValue, _, enabled):
                    let peer = peerValue.peer
                    peersToUpdate.append(peer)
                    let packed = String(peer.id.toInt64())
                    let rowId = seenPeerIds.insert(peer.id).inserted ? "peer:\(packed)" : "peer:\(packed):\(offset)"
                    let avatar = peerValue.isLookSavedMessage
                        ? LoomPeerAvatars.savedLookName(peer.id, accountPeerId: context.peerId)
                        : LoomPeerAvatars.name(peer.id)
                    let group = peer.isGroup || peer.isSupergroup
                    let isAccount = peer.id == context.peerId
                    let savedStatus = isAccount ? peerValue.savedStatus : nil
                    let presence = group || peer.isChannel || peerValue.ignoreStatus || savedStatus != nil ? nil : peerValue.presenceStatus(context.account)
                    let accent = peerValue.customTheme?.accentColor ?? theme.colors.accent
                    let gray = peerValue.customTheme?.grayTextColor ?? theme.colors.grayText
                    var rightActionRecords: [Value] = []
                    if !peerValue.rightActions.actions.isEmpty {
                        nextRightActions[peer.id] = peerValue.rightActions
                        for rightAction in peerValue.rightActions.actions {
                            let iconName = "selectPeersRight:\(packed):\(rightAction.index)"
                            nextImages[iconName] = rightAction.icon
                            let iconSize = rightAction.icon.backingSize
                            rightActionRecords.append(.record([
                                "id": .string(String(rightAction.index)),
                                "icon": .string(iconName),
                                "width": .double(Double(iconSize.width)),
                                "height": .double(Double(iconSize.height)),
                                "label": .string(rightAction.accessibilityLabel ?? ""),
                            ]))
                        }
                    }
                    let isSaved = peerValue.isLookSavedMessage && isAccount
                    let marks = isSaved ? SelectPeersLoomLibrary.emptyMarks : SelectPeersLoomLibrary.peerMarks(peer)
                    let nativeStatus = peer.isBot ? nil : presence?.text
                    let details: Value = nativeStatus == nil ? .record([
                        "addressName": peer.addressName.map(Value.string) ?? .null,
                        "bot": .bool(peer.isBot),
                        "channel": .bool(peer.isChannel),
                        "grayAccent": .bool(gray == accent),
                        "group": .bool(group),
                        "hasPresence": .bool(presence != nil),
                        "ignoreStatus": .bool(peerValue.ignoreStatus),
                        "savedStatus": savedStatus.map(Value.string) ?? .null,
                        "savedStatusAccent": .bool(theme.colors.grayText == accent),
                        "subscribers": peerValue.subscribers.map(Value.int) ?? .null,
                    ]) : .null
                    var trustFlags = 0
                    if !isSaved {
                        if peer.isVerified || peer.verificationIconFileId != nil { trustFlags |= 1 }
                        if peer.isFake { trustFlags |= 2 }
                        if peer.isScam { trustFlags |= 4 }
                    }
                    items.append(Self.peerShape.make([
                        .list(rightActionRecords),
                        .string(avatar),
                        .string(marks.badge),
                        details,
                        .bool(enabled),
                        .string(rowId),
                        .bool(isSaved),
                        .string("peer"),
                        .string(marks.leftMark),
                        .string(marks.mark),
                        .int(marks.markWidth),
                        .bool(peerValue.passLeftAction),
                        .string(packed),
                        nativeStatus.map(Value.string) ?? .null,
                        .bool(presence?.color == accent),
                        .bool(peerValue.selectLeft),
                        .string(peer.compactDisplayTitle),
                        .string(peer.displayTitle),
                        .int(trustFlags),
                    ]))
                case let .searchEmpty(_, icon):
                    let entryId = "searchEmpty:\(offset)"
                    let iconName = "selectPeersEmptyIcon:\(entryId)"
                    nextImages[iconName] = icon
                    let size = icon.backingSize
                    items.append(.record([
                        "id": .string(entryId),
                        "kind": .string("searchEmpty"),
                        "icon": .string(iconName),
                        "iconWidth": .double(Double(size.width)),
                        "iconHeight": .double(Double(size.height)),
                    ]))
                case let .botRequestEmpty(requirements, button, create):
                    let entryId = "botRequestEmpty"
                    if let create {
                        nextActions[entryId] = (0, { _ in create() })
                    }
                    items.append(.record([
                        "id": .string(entryId),
                        "kind": .string("botRequestEmpty"),
                        "spans": SelectPeersLoomLibrary.attributedSpans(requirements),
                        "requirements": .string(requirements.string),
                        "button": .string(button),
                    ]))
                }
            }

            remember(peersToUpdate)
            actionButtons = nextActions
            peerRightActions = nextRightActions
            imageSource.set(nextImages)

            return .record([
                "ready": .bool(true),
                "revision": .int(searchRevision),
                "items": .list(items),
            ])
        }

        func confirm(idsValue: Value, event: String, call: LoomCall) {
            let peerIds = SelectPeersLoomLibrary.peerIds(from: idsValue) ?? []
            let idStrings = peerIds.map { Value.string(String($0.toInt64())) }
            let peers = peerIds.compactMap { peersById[$0] }
            let account = context.account
            let confirmHandler = confirmation
            let signal = account.postbox.transaction { transaction -> Void in
                updatePeersCustom(
                    transaction: transaction,
                    peers: peers.filter { $0.id.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace },
                    update: { _, updated in updated }
                )
            } |> deliverOnMainQueue |> mapToSignal { () -> Signal<Bool, NoError> in
                confirmHandler(peerIds)
            } |> take(1) |> deliverOnMainQueue

            var replied = false
            confirmDisposable.set(signal.start(next: { accepted in
                replied = true
                call.send(event, [.bool(accepted), .list(idStrings)])
            }, completed: {
                if !replied {
                    call.send(event, [.bool(false), .list(idStrings)])
                }
            }))
        }

        func showContextMenu(peerIdString: String, call: LoomCall) {
            guard let raw = Int64(peerIdString),
                  let peer = peersById[PeerId(raw)],
                  let contextMenuItems = behavior.contextMenuItems,
                  let view = call.origin as? NSView,
                  let screen = LoomScreenController.owner(of: view) else {
                return
            }
            let close: () -> Void = { [weak screen] in
                screen?.finish(.null)
            }
            menuDisposable.set((contextMenuItems(peer, close) |> deliverOnMainQueue).start(next: { [weak screen] items in
                guard !items.isEmpty else { return }
                screen?.showMenu(items)
            }))
        }
    }

    static func peerIds(from value: Value) -> [PeerId]? {
        guard case let .list(items) = value else { return nil }
        return items.compactMap { item in
            if let raw = Int64(item.text) {
                return PeerId(raw)
            }
            return nil
        }
    }

    static func makeModal(
        context: any AccountContextProtocol,
        status: String?,
        settings: SelectPeerSettings,
        excludePeerIds: [PeerId],
        limit: Int32,
        confirmation: @escaping ([PeerId]) -> Signal<Bool, NoError>,
        behavior: SelectPeersBehavior?,
        linkInvation: ((Int) -> Void)?,
        selectedPeerIds: Set<PeerId>,
        okTitle: String,
        preventsConcurrentConfirmation: Bool
    ) -> Configuration? {
        guard let baseEnvironment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let resolvedBehavior = behavior ?? SelectContactsBehavior(settings: settings, excludePeerIds: excludePeerIds, limit: limit)
        let styling = customStyling(for: resolvedBehavior, baseEnvironment: baseEnvironment)
        let bundle = build(
            context: context,
            behavior: resolvedBehavior,
            linkInvation: linkInvation,
            selectedPeerIds: selectedPeerIds,
            okTitle: okTitle,
            preventsConcurrent: preventsConcurrentConfirmation,
            isNewGroup: false,
            confirmation: confirmation,
            onProceed: { _ in }
        )
        let isSingle = resolvedBehavior.limit == 1
        let buttonTitle: String? = isSingle ? nil : (resolvedBehavior.okTitle ?? okTitle)
        let meta: [String: Value] = isSingle ? ["button": .null] : [:]
        return Configuration(
            environment: styling.environment,
            presentation: styling.presentation,
            buttonTheme: styling.buttonTheme,
            buttonTitle: buttonTitle,
            meta: meta,
            state: ["subtitle": .string(status ?? "")],
            libraries: bundle.libraries,
            images: bundle.images
        )
    }

    static func makePushed(
        context: any AccountContextProtocol,
        titles: ComposeTitles,
        settings: SelectPeerSettings,
        excludePeerIds: [PeerId],
        limit: Int32,
        isNewGroup: Bool,
        selectedPeers: Set<PeerId>,
        onComplete: @escaping ([PeerId]) -> Void
    ) -> Configuration? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let behavior = SelectContactsBehavior(settings: settings, excludePeerIds: excludePeerIds, limit: limit)
        let bundle = build(
            context: context,
            behavior: behavior,
            linkInvation: nil,
            selectedPeerIds: selectedPeers,
            okTitle: titles.done,
            preventsConcurrent: false,
            isNewGroup: isNewGroup,
            confirmation: { _ in .single(true) },
            onProceed: onComplete
        )
        return Configuration(
            environment: environment,
            presentation: nil,
            buttonTheme: nil,
            buttonTitle: nil,
            meta: [:],
            state: [:],
            libraries: bundle.libraries,
            images: bundle.images
        )
    }

    static func installEntriesSource(
        in libraries: LoomLibraries,
        entriesOnMainQueue: @escaping () -> Signal<(Value, Bool), NoError>
    ) {
        libraries.implementSource("selectPeers.entries") { _, call, update in
            let view = call.origin as? LoomView
            let disposable = entriesOnMainQueue().start(next: { [weak view] value, updatedSearch in
                update(value)
                if updatedSearch, let view, let scroll = view.firstScroll(), scroll.scrollOffset.y != 0 {
                    view.scroll(scroll, toOffset: 0, animated: false)
                }
            })
            return { disposable.dispose() }
        }
    }

    private static func build(
        context: any AccountContextProtocol,
        behavior: SelectPeersBehavior,
        linkInvation: ((Int) -> Void)?,
        selectedPeerIds: Set<PeerId>,
        okTitle: String,
        preventsConcurrent: Bool,
        isNewGroup: Bool,
        confirmation: @escaping ([PeerId]) -> Signal<Bool, NoError>,
        onProceed: @escaping ([PeerId]) -> Void
    ) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let imageSource = DynamicImageSource(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let avatars = LoomPeerAvatars(account: context.account, fallback: imageSource)
        let session = Session(
            context: context,
            behavior: behavior,
            linkInvation: linkInvation,
            selectedPeerIds: selectedPeerIds,
            okTitle: okTitle,
            preventsConcurrent: preventsConcurrent,
            isNewGroup: isNewGroup,
            confirmation: confirmation,
            onProceed: onProceed,
            avatars: avatars,
            imageSource: imageSource
        )
        let libraries = LoomLibraries([LoomTelegramLibraries.selectPeers])

        libraries.implementSource("selectPeers.initial") { _, _, update in
            let limitsSignal: Signal<LimitsConfiguration?, NoError> = isNewGroup
                ? context.account.postbox.preferencesView(keys: [PreferencesKeys.limitsConfiguration]) |> map { values in
                    values.values[PreferencesKeys.limitsConfiguration]?.get(LimitsConfiguration.self)
                }
                : .single(nil)
            let disposable = (combineLatest(session.loadSelectedPeers(), limitsSignal) |> deliverOnMainQueue).start(next: { peers, limits in
                session.remember(peers)
                update(session.initialRecord(selected: peers, limits: limits))
            })
            return { disposable.dispose() }
        }

        installEntriesSource(in: libraries) {
            hiddenChatsFiltered(
                behavior,
                context: context,
                search: session.searchPromise.get() |> distinctUntilChanged,
                linkInvation: linkInvation
            ) |> deliverOnMainQueue |> map { entries, updatedSearch in
                (session.encodeEntries(entries, updatedSearch: updatedSearch), updatedSearch)
            }
        }

        libraries.implementAction("selectPeers.search") { args, _ in
            session.searchPromise.set(SearchState(state: .None, request: args.first?.text ?? ""))
        }

        libraries.implementAction("selectPeers.confirm") { args, call in
            guard args.count >= 2 else { return }
            session.confirm(idsValue: args[1], event: args[0].text, call: call)
        }

        libraries.implementAction("selectPeers.proceed") { args, _ in
            guard let ids = args.first.flatMap(peerIds(from:)) else { return }
            session.onProceed(ids)
        }

        libraries.implementAction("selectPeers.action") { args, _ in
            guard let entryId = args.first?.text, let handler = session.actionButtons[entryId] else { return }
            handler.action(handler.index)
        }

        libraries.implementAction("selectPeers.peerAction") { args, _ in
            guard args.count >= 2,
                  let rawPeerId = Int64(args[0].text),
                  let actionIndex = Int(args[1].text) else {
                return
            }
            let peerId = PeerId(rawPeerId)
            session.peerRightActions[peerId]?.callback(peerId, actionIndex)
        }

        libraries.implementAction("selectPeers.menu") { args, call in
            guard let id = args.first?.text else { return }
            session.showContextMenu(peerIdString: id, call: call)
        }

        libraries.implementAction("selectPeers.limitReached") { _, _ in
            session.behavior.limitReached()
        }

        libraries.implement("selectPeers.groupedCount") { args in
            .string(args.first?.asInt?.formattedWithSeparator ?? "")
        }

        return (libraries, avatars)
    }

    private static func customStyling(
        for behavior: SelectPeersBehavior,
        baseEnvironment: LoomUIEnvironment
    ) -> (environment: LoomUIEnvironment, presentation: TelegramPresentationTheme?, buttonTheme: (() -> ModalViewController.Theme)?) {
        let custom = behavior.customTheme()
        let isDefault = custom.backgroundColor == theme.colors.background
            && custom.textColor == theme.colors.text
            && custom.accentColor == theme.colors.accent
            && custom.grayBackground == theme.colors.grayBackground
            && custom.grayTextColor == theme.colors.grayText
            && custom.highlightColor == theme.colors.grayHighlight
            && custom.borderColor == theme.colors.border
            && custom.underSelectedColor == theme.colors.underSelectedColor
            && custom.accentSelectColor == theme.colors.accentSelect
            && custom.redColor == theme.colors.redUI
        guard !isDefault else {
            return (baseEnvironment, nil, nil)
        }
        let isDarkCustom = custom.appearance.loomIsDark
        let presentation: TelegramPresentationTheme? = isDarkCustom ? TelegramThemeHooks.shared.darkAppearance() : nil
        let sourceEnvironment = presentation.flatMap { InputDataUIHooks.shared.loomEnvironment($0) } ?? baseEnvironment
        let environment = sourceEnvironment.derived {
            var context = sourceEnvironment.refresh()
            let current = behavior.customTheme()
            context.theme.colors["card"] = current.backgroundColor.cgColor
            context.theme.colors["surface"] = current.grayBackground.cgColor
            context.theme.colors["text"] = current.textColor.cgColor
            context.theme.colors["secondary"] = current.grayTextColor.cgColor
            context.theme.colors["highlight"] = current.highlightColor.cgColor
            context.theme.colors["separator"] = current.borderColor.cgColor
            context.theme.colors["accent"] = current.accentColor.cgColor
            context.theme.colors["accentText"] = current.underSelectedColor.cgColor
            context.theme.colors["accentSelect"] = current.accentSelectColor.cgColor
            context.theme.colors["red"] = current.redColor.cgColor
            return context
        }
        let buttonTheme: () -> ModalViewController.Theme = {
            let current = behavior.customTheme()
            return ModalViewController.Theme(
                text: current.textColor,
                grayText: current.grayTextColor,
                background: current.backgroundColor,
                border: .clear,
                accent: current.accentColor,
                grayForeground: current.grayBackground,
                listBackground: current.backgroundColor
            )
        }
        return (environment, presentation, buttonTheme)
    }

    private struct PeerMarks {
        let badge: String
        let mark: String
        let markWidth: Int
        let leftMark: String
    }

    private static let emptyMarks = PeerMarks(badge: "", mark: "", markWidth: 16, leftMark: "")

    private static func hasPeerStatusControl(_ peer: Peer, left: Bool) -> Bool {
        (peer.isVerified || peer.isScam || peer.isFake || peer.isPremium || peer.emojiStatus != nil) && !left || (left && peer.verificationIconFileId != nil)
    }

    private static func peerStatusControlSize(_ peer: Peer, left: Bool) -> NSSize? {
        guard hasPeerStatusControl(peer, left: left) else { return nil }
        var addition: NSSize = .zero
        if peer.isScam || peer.isFake {
            addition.width += 20
        }
        if peer.isVerified && peer.emojiStatus != nil, !left {
            addition.width += 18
        }
        return NSMakeSize(16 + addition.width, 16 + addition.height)
    }

    private static func peerMarks(_ peer: Peer) -> PeerMarks {
        let id = String(peer.id.toInt64())
        var badge = ""
        var mark = ""
        var markWidth = 16
        var leftMark = ""
        if hasPeerStatusControl(peer, left: false) {
            if peer.emojiStatus != nil, !peer.isScam, !peer.isFake {
                mark = "peerStatus:\(id)"
                markWidth = Int(peerStatusControlSize(peer, left: false)?.width ?? 16)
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
        if hasPeerStatusControl(peer, left: true) {
            leftMark = "peerStatus:\(id):left"
        }
        return PeerMarks(
            badge: badge,
            mark: mark,
            markWidth: markWidth,
            leftMark: leftMark
        )
    }

    private static func attributedSpans(_ attributed: NSAttributedString) -> Value {
        var spans: [Value] = []
        let nsString = attributed.string as NSString
        let fullRange = NSRange(location: 0, length: nsString.length)
        attributed.enumerateAttributes(in: fullRange, options: []) { attrs, range, _ in
            let text = nsString.substring(with: range)
            guard !text.isEmpty else { return }
            var record: [String: Value] = ["text": .string(text)]
            if let font = attrs[.font] as? NSFont {
                record["size"] = .double(Double(font.pointSize))
                let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
                let weight = (traits?[.weight] as? NSNumber)?.doubleValue ?? 0
                if weight >= NSFont.Weight.medium.rawValue {
                    record["weight"] = .string("medium")
                }
            }
            if let color = attrs[.foregroundColor] as? NSColor {
                if color == theme.colors.listGrayText {
                    record["color"] = .string("listGray")
                } else if color == theme.colors.grayText {
                    record["color"] = .string("secondary")
                } else if color == theme.colors.text {
                    record["color"] = .string("text")
                } else if color == theme.colors.accent {
                    record["color"] = .string("accent")
                } else {
                    record["color"] = .string(hexColor(color))
                }
            }
            spans.append(.record(record))
        }
        return .list(spans)
    }

    private static func hexColor(_ color: NSColor) -> String {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let r = Int(round(max(0, min(1, srgb.redComponent)) * 255))
        let g = Int(round(max(0, min(1, srgb.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, srgb.blueComponent)) * 255))
        let a = Int(round(max(0, min(1, srgb.alphaComponent)) * 255))
        if a < 255 {
            return String(format: "#%02x%02x%02x%02x", r, g, b, a)
        }
        return String(format: "#%02x%02x%02x", r, g, b)
    }

    private static func flippedVertically(_ image: CGImage) -> CGImage {
        guard let data = image.dataProvider?.data as Data?, let space = image.colorSpace else {
            return image
        }
        let row = image.bytesPerRow
        var flipped = Data(count: data.count)
        flipped.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                guard let dst = out.baseAddress, let src = input.baseAddress else { return }
                for y in 0..<image.height {
                    let from = (image.height - 1 - y) * row
                    dst.advanced(by: y * row).copyMemory(from: src.advanced(by: from), byteCount: row)
                }
            }
        }
        guard let provider = CGDataProvider(data: flipped as CFData),
              let result = CGImage(
                width: image.width,
                height: image.height,
                bitsPerComponent: image.bitsPerComponent,
                bitsPerPixel: image.bitsPerPixel,
                bytesPerRow: row,
                space: space,
                bitmapInfo: image.bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: image.shouldInterpolate,
                intent: image.renderingIntent
              ) else {
            return image
        }
        return result
    }
}
