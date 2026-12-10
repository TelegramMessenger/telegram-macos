import AppAnalytics
import AlertsUI
import LockdownDialogs
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaUtils
import InAppSettings
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import ChatHistoryModel
import LocalAnimations
import ChatModeTypes
import LoomCore
import LoomUI

final class ChatInputNewsLoomModel {
    struct Glyph {
        let id: Int
        var text: String
        var weight: String
        var color: String
        var x: CGFloat
        var width: CGFloat
        var height: CGFloat
        var leaving: Bool
        var since: Double
        var delay: Double
    }

    struct Picture {
        let key: Int
        let name: String
        let size: CGFloat
        var frame: NSRect
        var since: Double
    }

    struct Glare {
        let key: Int
        let since: Double
        let from: CGFloat
        var to: CGFloat
    }

    static let transitionDuration: Double = 0.35
    static let rollingMotionDuration: Double = 0.4
    static let rollingAlphaDuration: Double = 0.18
    static let rollingBlurInDuration: Double = 0.2
    static let rollingBlurRadius: Double = 6
    static let rollingOffset: CGFloat = 0.4
    static let rollingDelayPerPoint: Double = 0.002
    static let fadeDuration: Double = 0.2

    let images = ChatLoomImageMap(prefix: "chatInputNews", unique: true)
    private(set) var glyphs: [Glyph] = []
    private(set) var titleSize: NSSize = .zero
    private var nextId = 0
    private(set) var icon: Picture?
    private(set) var chevron: Picture?
    private(set) var iconGhosts: [Picture] = []
    private(set) var chevronGhosts: [Picture] = []
    private(set) var accentOn = false
    private var accentFade: (from: Double, to: Double, duration: Double, since: Double)?
    private(set) var accentColor = ""
    private(set) var glare: Glare?
    private var pendingGlare: (from: CGFloat, since: Double)?
    private var motion: Value = .record(LoomRecord(["duration": .double(0)]))
    private var roll: Value = .record(LoomRecord(["duration": .double(0)]))
    private var layout: (size: NSSize, container: NSRect, content: NSRect, title: NSRect)?
    var onExpire: (() -> Void)?
    private(set) var applied = false

    var iconWidth: CGFloat {
        icon.map { $0.size + 6 } ?? 0
    }

    var chevronWidth: CGFloat {
        chevron != nil ? 14 + 6 : 0
    }

    func apply(text: String, font: NSFont, color: NSColor, icon iconImage: CGImage?, iconSize: CGFloat, chevron chevronImage: CGImage?, accent: Bool, accentColor: NSColor, animated: Bool, glareFrom: CGFloat?) {
        let now = CACurrentMediaTime()
        applied = true
        if !animated {
            iconGhosts.removeAll()
            chevronGhosts.removeAll()
            glyphs.removeAll { $0.leaving }
            glare = nil
        }
        applyTitle(text: text, font: font, color: color, animated: animated, now: now)

        if animated, let current = icon {
            nextId += 1
            iconGhosts.append(Picture(key: nextId, name: current.name, size: current.size, frame: current.frame, since: now))
        }
        if let iconImage {
            nextId += 1
            let name = images.name("icon.\(nextId)", iconImage)
            icon = Picture(key: 0, name: name, size: iconSize, frame: icon?.frame ?? .zero, since: animated ? now : 0)
        } else {
            icon = nil
        }

        if let chevronImage {
            nextId += 1
            let name = images.name("chevron.\(nextId)", chevronImage)
            if let current = chevron {
                chevron = Picture(key: 0, name: name, size: 14, frame: current.frame, since: animated ? current.since : 0)
            } else {
                chevron = Picture(key: 0, name: name, size: 14, frame: .zero, since: animated ? now : 0)
            }
        } else {
            if animated, let current = chevron {
                nextId += 1
                chevronGhosts.append(Picture(key: nextId, name: current.name, size: current.size, frame: current.frame, since: now))
            }
            chevron = nil
        }

        self.accentColor = ChatInputStateLoomContent.color(accentColor)
        if animated, accentOn != accent {
            accentFade = (from: accentOn ? 1 : 0, to: accent ? 1 : 0, duration: accent ? 0.18 : ChatInputNewsLoomModel.transitionDuration, since: now)
        } else if !animated {
            accentFade = nil
        }
        accentOn = accent
        if animated, let glareFrom {
            pendingGlare = (from: glareFrom, since: now)
        } else {
            pendingGlare = nil
        }
        keepImages()
        if animated {
            let maxDelay = glyphs.filter { $0.leaving }.map { $0.delay }.max() ?? 0
            let expiry = max(ChatInputNewsLoomModel.fadeDuration, maxDelay + ChatInputNewsLoomModel.rollingMotionDuration, ChatInputNewsLoomModel.transitionDuration + 0.1) + 0.05
            DispatchQueue.main.asyncAfter(deadline: .now() + expiry) { [weak self] in
                self?.expire(before: now)
            }
        }
    }

    private func expire(before time: Double) {
        let ghosts = iconGhosts.count + chevronGhosts.count + glyphs.filter { $0.leaving }.count
        iconGhosts.removeAll { $0.since <= time }
        chevronGhosts.removeAll { $0.since <= time }
        glyphs.removeAll { $0.leaving && $0.since <= time }
        var changed = ghosts != iconGhosts.count + chevronGhosts.count + glyphs.filter { $0.leaving }.count
        if let glare, glare.since <= time {
            self.glare = nil
            changed = true
        }
        if changed {
            keepImages()
            onExpire?()
        }
    }

    private func keepImages() {
        var names = Set<String>()
        if let icon { names.insert(icon.name) }
        if let chevron { names.insert(chevron.name) }
        for ghost in iconGhosts + chevronGhosts { names.insert(ghost.name) }
        images.keep(names)
    }

    private func applyTitle(text: String, font: NSFont, color: NSColor, animated: Bool, now: Double) {
        let value = DynamicCounterTextView.make(for: text, count: text, font: font, textColor: color, width: .greatestFiniteMagnitude, kerned: true, rolling: true)
        let segments = value.values.map { $0.0.attributedString.string }
        var offsets: [CGFloat]?
        let full = TextViewLayout(.initialize(string: segments.joined(), color: color, font: font), maximumNumberOfLines: 1)
        full.measure(width: .greatestFiniteMagnitude)
        if let line = full.lines.first {
            var values: [CGFloat] = []
            var utf16Index = 0
            for segment in segments {
                values.append(CTLineGetOffsetForStringIndex(line.line, utf16Index, nil) + line.frame.minX)
                utf16Index += segment.utf16.count
            }
            offsets = values
        }
        titleSize = value.size
        let weight = ChatInputAccessoryLoomContent.weight(font)
        let hex = ChatInputStateLoomContent.color(color)

        let live = glyphs.filter { !$0.leaving }
        let old = live.map { $0.text }
        let new = segments
        var prefix = 0
        while prefix < min(old.count, new.count), old[prefix] == new[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < min(old.count, new.count) - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
            suffix += 1
        }
        var kept: [Int: Glyph] = [:]
        var removed: [Glyph] = []
        for (index, glyph) in live.enumerated() {
            if index < prefix {
                kept[index] = glyph
            } else if index >= old.count - suffix {
                kept[index - old.count + new.count] = glyph
            } else {
                removed.append(glyph)
            }
        }

        var next: [Glyph] = glyphs.filter { $0.leaving }
        let outFirstX = removed.map { $0.x + $0.width / 2 }.min()
        for var glyph in removed {
            guard animated else { continue }
            glyph.leaving = true
            glyph.since = now
            glyph.delay = Double(max(0, glyph.x + glyph.width / 2 - (outFirstX ?? glyph.x))) * ChatInputNewsLoomModel.rollingDelayPerPoint
            next.append(glyph)
        }

        var inFirstX: CGFloat?
        var x: CGFloat = 0
        for (index, layout) in value.values.enumerated() {
            if let offsets, index < offsets.count {
                x = offsets[index]
            }
            let origin = x
            let size = layout.0.layoutSize
            x += layout.0.attributedString.string == " " ? 4 : size.width
            if var glyph = kept[index] {
                glyph.text = segments[index]
                glyph.weight = weight
                glyph.color = hex
                glyph.x = origin
                glyph.width = size.width
                glyph.height = size.height
                next.append(glyph)
                continue
            }
            nextId += 1
            var delay: Double = 0
            if animated {
                let firstX = inFirstX ?? origin
                inFirstX = firstX
                delay = Double(max(0, origin - firstX)) * ChatInputNewsLoomModel.rollingDelayPerPoint
            }
            next.append(Glyph(id: nextId, text: segments[index], weight: weight, color: hex, x: origin, width: size.width, height: size.height, leaving: false, since: animated ? now : 0, delay: delay))
        }
        glyphs = next
    }

    func layout(size: NSSize, container: NSRect, content: NSRect, title: NSRect, transition: ContainedViewLayoutTransition, scale: CGFloat) {
        self.layout = (size, container, content, title)
        motion = ChatInputButtonsLoomMotion.record(transition)
        roll = transition.isAnimated
            ? ChatInputButtonsLoomMotion.spring(duration: ChatInputNewsLoomModel.rollingMotionDuration)
            : ChatInputButtonsLoomMotion.record(.immediate)
        if var current = icon {
            current.frame = NSRect(x: 0, y: floorToScreenPixels(scale, (content.height - current.size) / 2), width: current.size, height: current.size)
            icon = current
        }
        if var current = chevron {
            current.frame = NSRect(x: iconWidth + title.width + 6, y: floorToScreenPixels(scale, (content.height - 14) / 2), width: 14, height: 14)
            chevron = current
        }
        if let pending = pendingGlare {
            pendingGlare = nil
            if container.width > 0, container.height > 0, pending.from > 0 {
                nextId += 1
                glare = Glare(key: nextId, since: pending.since, from: pending.from, to: container.width)
            }
        }
    }

    private func fade(_ since: Double, from: Double, to: Double) -> Value {
        since > 0 ? .list([.double(from), .double(to)]) : .list([])
    }

    private func picture(_ picture: Picture, ghost: Bool) -> Value {
        .record(LoomRecord([
            "key": .int(picture.key),
            "name": .string(picture.name),
            "size": .double(Double(picture.size)),
            "x": .double(Double(picture.frame.minX)),
            "y": .double(Double(picture.frame.minY)),
            "fo": ghost ? fade(picture.since, from: 1, to: 0) : fade(picture.since, from: 0, to: 1),
            "since": .double(picture.since),
        ]))
    }

    private func glyph(_ glyph: Glyph) -> Value {
        let animates = glyph.since > 0
        let shift = Double(glyph.height * ChatInputNewsLoomModel.rollingOffset)
        let scale: [Double] = glyph.leaving ? ChatInputLoomSpring.legacy(from: 1, to: 0.01) : ChatInputLoomSpring.legacy(from: 0.001, to: 1)
        let y: [Double] = glyph.leaving ? ChatInputLoomSpring.legacy(from: 0, to: -shift) : ChatInputLoomSpring.legacy(from: shift, to: 0)
        return .record(LoomRecord([
            "id": .int(glyph.id),
            "text": .string(glyph.text),
            "weight": .string(glyph.weight),
            "color": .string(glyph.color),
            "x": .double(Double(glyph.x)),
            "out": .bool(glyph.leaving),
            "ks": animates ? .list(scale.map(Value.double)) : .list([]),
            "ky": animates ? .list(y.map(Value.double)) : .list([]),
            "kt": animates ? .list(ChatInputLoomSpring.times()) : .list([]),
            "ko": animates ? (glyph.leaving ? .list([.double(1), .double(0)]) : .list([.double(0), .double(1)])) : .list([]),
            "kb": animates ? (glyph.leaving ? .list([.double(0), .double(ChatInputNewsLoomModel.rollingBlurRadius)]) : .list([.double(ChatInputNewsLoomModel.rollingBlurRadius), .double(0)])) : .list([]),
            "kbd": .double(glyph.leaving ? ChatInputNewsLoomModel.rollingAlphaDuration : ChatInputNewsLoomModel.rollingBlurInDuration),
            "since": .double(glyph.since),
            "delay": .double(glyph.delay),
        ]))
    }

    private func glareRecord(height: CGFloat) -> [Value] {
        guard let glare else { return [] }
        let band = height * 1.1
        let width = glare.to
        return [.record(LoomRecord([
            "key": .int(glare.key),
            "w": .double(Double(width)),
            "band": .double(Double(band)),
            "bh": .double(Double(height * 2.5)),
            "bx": .double(Double(width + band - band / 2)),
            "by": .double(Double(height / 2 - height * 1.25)),
            "angle": .double(-0.45 * 180 / .pi),
            "sx": .list([.double(Double(-(width + band * 2))), .double(0)]),
            "sd": .double(ChatInputNewsLoomModel.transitionDuration + 0.1),
            "ws": .list(ChatInputLoomSpring.legacy(from: Double(glare.from), to: Double(width)).map(Value.double)),
            "wt": .list(ChatInputLoomSpring.times()),
            "wd": .double(ChatInputNewsLoomModel.transitionDuration),
            "since": .double(glare.since),
        ]))]
    }

    func record() -> Value? {
        guard let layout else { return nil }
        let container = layout.container
        let content = layout.content
        let title = layout.title
        let fade = accentFade
        var fields: [String: Value] = [
            "w": .double(Double(container.width)),
            "h": .double(Double(container.height)),
            "accent": .string(accentColor),
            "accentOn": .bool(accentOn),
            "aw": .double(Double(max(0, container.width - 4))),
            "ah": .double(Double(max(0, container.height - 4))),
            "af": fade.map { .list([.double($0.from), .double($0.to)]) } ?? .list([]),
            "afd": .double(fade?.duration ?? 0.2),
            "afs": .double(fade?.since ?? 0),
            "glares": .list(glareRecord(height: container.height)),
            "cx": .double(Double(content.minX)),
            "cw": .double(Double(content.width)),
            "tx": .double(Double(title.minX)),
            "ty": .double(Double(title.minY)),
            "tw": .double(Double(title.width)),
            "th": .double(Double(title.height)),
            "glyphs": .list(glyphs.map(glyph)),
            "iconGhosts": .list(iconGhosts.map { picture($0, ghost: true) }),
            "chevronGhosts": .list(chevronGhosts.map { picture($0, ghost: true) }),
            "motion": motion,
            "roll": roll,
            "fd": .double(ChatInputNewsLoomModel.fadeDuration),
        ]
        fields["icon"] = icon.map { picture($0, ghost: false) } ?? .string("")
        fields["chevron"] = chevron.map { picture($0, ghost: false) } ?? .string("")
        return .record(LoomRecord(fields))
    }
}

final class ChatInputNewsChannelActions {
    enum Mode: Equatable {
        case add
        case addedToNews
        case addedToChats(muted: Bool)
    }

    struct ActionContext {
        let context: any AccountContextProtocol
        let data: ChatState.NewsChannelData
        let analyticsContext: AnalyticsContext
        let isCurrent: () -> Bool
    }

    private(set) var data: ChatState.NewsChannelData?
    private(set) weak var chatInteraction: ChatInteraction?
    private(set) var isAddingToNews: Bool = false
    private(set) var isArchived: Bool = false
    private var observedPeerId: PeerId?
    private var generation: UInt64 = 0
    private let newsDisposable = MetaDisposable()
    private let groupDisposable = MetaDisposable()
    private let actionDisposable = MetaDisposable()
    private let menuActionDisposable = MetaDisposable()
    var onChange: (() -> Void)?

    deinit {
        newsDisposable.dispose()
        groupDisposable.dispose()
        actionDisposable.dispose()
        menuActionDisposable.dispose()
    }

    var mode: Mode {
        guard let data = data else {
            return .add
        }
        if data.isMember {
            return .addedToChats(muted: data.isMuted)
        }
        return data.isInNews || isAddingToNews ? .addedToNews : .add
    }

    func bind(data: ChatState.NewsChannelData, chatInteraction: ChatInteraction) {
        if self.chatInteraction !== chatInteraction || self.data?.peerId != data.peerId {
            generation &+= 1
            menuActionDisposable.set(nil)
            newsDisposable.set(nil)
            actionDisposable.set(nil)
            groupDisposable.set(nil)
            observedPeerId = nil
            isAddingToNews = false
            isArchived = false
        }
        self.data = data
        self.chatInteraction = chatInteraction
        if data.isInNews || data.isMember {
            isAddingToNews = false
        }
        if observedPeerId != data.peerId {
            observedPeerId = data.peerId
            isAddingToNews = false
            let generation = self.generation
            groupDisposable.set((chatInteraction.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ChatListGroup(id: data.peerId)) |> deliverOnMainQueue).start(next: { [weak self] group in
                guard let self, self.generation == generation else { return }
                self.isArchived = group == .archive
            }))
        }
    }

    private func capture() -> ActionContext? {
        guard let data, let chatInteraction else { return nil }
        let context = chatInteraction.context
        let generation = self.generation
        let location = chatInteraction.chatLocation
        let analyticsContext = chatInteraction.captureAnalyticsContext(sourcePeerId: data.peerId)
        return ActionContext(context: context, data: data, analyticsContext: analyticsContext, isCurrent: { [weak self, weak chatInteraction] in
            guard let self, let chatInteraction else { return false }
            return self.generation == generation && self.chatInteraction === chatInteraction && self.data?.peerId == data.peerId && chatInteraction.chatLocation == location
        })
    }

    private func afterMenuCloses(_ origin: ActionContext, isCurrent: @escaping () -> Bool, action: @escaping (ActionContext) -> Void) {
        guard isCurrent() else { return }
        let signal = Signal<Void, NoError>.single(Void()) |> delay(0.2, queue: Queue.mainQueue())
        menuActionDisposable.set(origin.analyticsContext.preservingPresentation(signal).start(next: {
            guard isCurrent() else { return }
            action(origin)
        }))
    }

    func makeMenu() -> ContextMenu? {
        guard mode != .add, let origin = capture() else { return nil }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        let selectedMode = mode
        let archived = isArchived
        var consumed = false
        let isCurrent: () -> Bool = { [weak self] in
            guard let self else { return false }
            return origin.isCurrent() && self.mode == selectedMode && self.isArchived == archived
        }
        let schedule: (@escaping (ActionContext) -> Void) -> Void = { [weak self] action in
            guard !consumed, isCurrent(), let self else { return }
            consumed = true
            self.afterMenuCloses(origin, isCurrent: isCurrent, action: action)
        }
        let menu = ContextMenu(betterInside: true)
        menu.delegate = menu
        var menuPresentation: AnalyticsPresentation? = origin.analyticsContext.beginPresentation()
        menu.onShow = { _ in menuPresentation = origin.analyticsContext.beginPresentation() }
        menu.onClose = {
            menuPresentation?.end()
            menuPresentation = nil
        }
        switch selectedMode {
        case .add:
            return nil
        case .addedToNews:
            menu.addItem(ContextMenuItem(L.chat.inputStateContainersAddToChats, handler: { [weak self] in
                schedule { [weak self] origin in self?.addToChats(origin) }
            }, itemImage: MenuAnimation.menu_message.value))
            menu.addItem(ContextMenuItem(L.chat.inputStateContainersRemoveFromNews, handler: { [weak self] in
                schedule { [weak self] origin in self?.removeFromNews(origin) }
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        case let .addedToChats(muted):
            menu.addItem(ContextMenuItem(muted ? L.chat.inputStateContainersNotify : L.chat.inputStateContainersDoNotNotify, handler: { [weak self] in
                schedule { [weak self] origin in self?.toggleMute(origin) }
            }, itemImage: muted ? MenuAnimation.menu_unmuted.value : MenuAnimation.menu_mute.value))
            menu.addItem(ContextMenuItem(isArchived ? L.chat.contextUnarchive : L.chat.contextArchive, handler: { [weak self] in
                schedule { [weak self] origin in self?.toggleArchive(origin, archived: archived) }
            }, itemImage: isArchived ? MenuAnimation.menu_unarchive.value : MenuAnimation.menu_archive.value))
            menu.addItem(ContextMenuItem(L.chat.inputStateContainersRemoveFromChats, handler: { [weak self] in
                schedule { [weak self] origin in self?.removeFromChats(origin) }
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_leave.value))
        }
        return menu
    }

    private func presentJoinError(_ error: JoinChannelError, origin: ActionContext) {
        guard origin.isCurrent() else { return }
        let context = origin.context
        switch error {
        case .tooMuchJoined:
            ChatNavigationHooks.shared.showInactiveChannelsOnJoinObserved(context, analyticsContext: origin.analyticsContext)
        case .inviteRequestSent:
            showModalText(for: context.window, text: L.chat.sendJoinRequestInfo, title: L.chat.sendJoinRequestTitle)
        default:
            showModalText(for: context.window, text: L.unscoped.unknownError)
        }
    }

    private func setAdding(_ value: Bool) {
        isAddingToNews = value
        onChange?()
    }

    func addToNews() {
        if let chatInteraction = self.chatInteraction, chatInteraction.hiddenChatsFloor != nil {
            chatInteraction.joinChannel()
            return
        }
        guard mode == .add, !isAddingToNews, let origin = capture() else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        let context = origin.context
        let peerId = origin.data.peerId
        let title = origin.data.title
        let request = MetaDisposable()
        newsDisposable.set(request)
        setAdding(true)
        guard origin.isCurrent() else { return }
        var received = false
        let signal = context.engine.peers.joinChannel(peerId: peerId, hash: nil, forNews: true) |> take(1) |> deliverOnMainQueue
        request.set(origin.analyticsContext.preservingPresentation(signal).start(next: { [weak self] result in
            guard let self, origin.isCurrent() else { return }
            received = true
            switch result {
            case .joined:
                showModalText(for: context.window, text: L.chat.inputStateContainersAddedToNewsConfirmation(title))
            case let .webView(webView):
                self.setAdding(false)
                guard origin.isCurrent() else { return }
                ChatNavigationHooks.shared.openJoinChatBotWebViewObserved(context, webView.botPeer.id, webView.url, webView.queryId, peerId, analyticsContext: origin.analyticsContext)
            }
        }, error: { [weak self] error in
            guard let self, origin.isCurrent() else { return }
            self.setAdding(false)
            self.presentJoinError(error, origin: origin)
        }, completed: { [weak self] in
            guard !received, let self, origin.isCurrent() else { return }
            self.setAdding(false)
        }))
    }

    private func removeFromNews(_ origin: ActionContext) {
        guard origin.isCurrent(), !origin.data.isMember else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        let context = origin.context
        confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: L.confirm.delete, information: origin.data.title, action: L.confirm.delete) { [weak self] confirmed in
            guard confirmed, origin.isCurrent() else { return }
            self?.actionDisposable.set(origin.analyticsContext.preservingPresentation(context.engine.peers.removePeerChat(peerId: origin.data.peerId, reportChatSpam: false)).start())
            showModalText(for: context.window, text: L.chat.inputStateContainersRemovedFromNewsConfirmation(origin.data.title))
        }
    }

    private func addToChats(_ origin: ActionContext) {
        if let chatInteraction = self.chatInteraction, chatInteraction.hiddenChatsFloor != nil {
            chatInteraction.joinChannel()
            return
        }
        guard origin.isCurrent() else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        let context = origin.context
        let peerId = origin.data.peerId
        let title = origin.data.title
        let request = MetaDisposable()
        actionDisposable.set(request)
        let signal = showModalProgress(signal: context.engine.peers.joinChannel(peerId: peerId, hash: nil) |> take(1) |> deliverOnMainQueue, for: context.window)
        guard origin.isCurrent() else { request.dispose(); return }
        request.set(origin.analyticsContext.preservingPresentation(signal).start(next: { result in
            guard origin.isCurrent() else { return }
            switch result {
            case .joined:
                _ = origin.analyticsContext.preservingPresentation(context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: nil, muteInterval: Int32.max)).start()
                showModalText(for: context.window, text: L.chat.inputStateContainersAddedToChatsConfirmation(title))
            case let .webView(webView):
                ChatNavigationHooks.shared.openJoinChatBotWebViewObserved(context, webView.botPeer.id, webView.url, webView.queryId, peerId, analyticsContext: origin.analyticsContext)
            }
        }, error: { [weak self] error in
            self?.presentJoinError(error, origin: origin)
        }))
    }

    private func toggleMute(_ origin: ActionContext) {
        guard origin.isCurrent() else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        actionDisposable.set(origin.analyticsContext.preservingPresentation(origin.context.engine.peers.togglePeerMuted(peerId: origin.data.peerId, threadId: nil)).start())
    }

    private func toggleArchive(_ origin: ActionContext, archived: Bool) {
        guard origin.isCurrent() else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        actionDisposable.set(origin.analyticsContext.preservingPresentation(origin.context.engine.peers.updatePeersGroupIdInteractively(peerIds: [origin.data.peerId], groupId: archived ? .root : .archive)).start())
    }

    private func removeFromChats(_ origin: ActionContext) {
        guard origin.isCurrent() else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        let context = origin.context
        let title = origin.data.title
        let request = MetaDisposable()
        actionDisposable.set(request)
        let signal = confirmLockdownDestructiveActionSignal(for: context.window, scope: .extended, title: L.confirm.delete, information: title, action: L.confirm.delete)
            |> mapToSignal { confirmed -> Signal<Bool, NoError> in
                guard confirmed, origin.isCurrent() else { return .single(false) }
                return showModalProgress(signal: context.engine.peers.removePeerChat(peerId: origin.data.peerId, reportChatSpam: false), for: context.window)
                    |> map { _ in true }
            }
        guard origin.isCurrent() else { request.dispose(); return }
        request.set(origin.analyticsContext.preservingPresentation(signal).start(next: { removed in
            guard removed, origin.isCurrent() else { return }
            showModalText(for: context.window, text: L.chat.inputStateContainersRemovedFromChatsConfirmation(title))
        }))
    }

    struct Look {
        let text: String
        let font: NSFont
        let textColor: NSColor
        let icon: CGImage?
        let iconSize: CGFloat
        let chevron: CGImage?
    }

    static func appearance(_ mode: Mode, theme activeTheme: TelegramPresentationTheme) -> Look {
        switch mode {
        case .add:
            let color = activeTheme.colors.underSelectedColor
            return Look(text: L.chat.inputStateContainersAddToNews, font: .medium(.title), textColor: color, icon: newsChannelPlusIcon(color), iconSize: 14, chevron: nil)
        case .addedToNews:
            let color = activeTheme.colors.text
            return Look(text: L.chat.inputStateContainersAddedToNews, font: .normal(.title), textColor: color, icon: nil, iconSize: 20, chevron: activeTheme.icons.general_chevron_down.highlight(color: color))
        case let .addedToChats(muted):
            let color = activeTheme.colors.text
            return Look(text: L.chat.inputStateContainersAddedToChats, font: .normal(.title), textColor: color, icon: (muted ? activeTheme.icons.chat_filter_muted : activeTheme.icons.chat_filter_unmuted).highlight(color: color), iconSize: 20, chevron: activeTheme.icons.general_chevron_down.highlight(color: color))
        }
    }

    static func containerFrame(size: NSSize, contentWidth: CGFloat, mode: Mode, scale: CGFloat) -> NSRect {
        let edge: CGFloat = 10
        let contentHeight = size.height - ChatInputView.inputBottomInset
        let padding: CGFloat = mode == .add ? 96 : 64
        let containerWidth = min(contentWidth + padding, size.width - edge * 2)
        return NSMakeRect(floorToScreenPixels(scale, (size.width - containerWidth) / 2), 0, containerWidth, contentHeight)
    }
}
