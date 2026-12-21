import Cocoa
import ChatDrawnRows
import ChatHistoryModel
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import TelegramUtils
import LoomAppKit; import ColorEquality; import FoundationUtils

extension ChatHistoryEntry.TopicType {
    public var title: String {
        switch self {
        case let .peer(peer):
            return peer._asPeer().displayTitle
        case let .topic(_, info):
            return info.title
        }
    }
    public var threadId: Int64 {
        switch self {
        case let .peer(peer):
            return peer.id.toInt64()
        case let .topic(threadId, _):
            return threadId
        }
    }
}

final class ChatLoomHistoryTopicMount {
    private let screen: LoomEmbeddedScreen
    private let registry: LoomHostText
    private let assets: ChatLoomDrawnServiceAssets
    private let floating: Bool
    private(set) var item: ChatLoomHistoryTopicItem
    private var hidden: Bool
    private var displayedLayout: LoomHostTextLayout?
    private var paletteIdentity: Int?
    private var spans: Value = .list([])
    private var published: Value = .null
    private var allowsBlur = false
    private var tint: NSColor { floating && allowsBlur ? item.presentation.colors.text : item.color }

    var view: LoomView { screen.view }

    init?(item: ChatLoomHistoryTopicItem, frame: CGRect, floating: Bool, hidden: Bool = false, list: ChatLoomHistoryList) {
        let context = item.context
        let appearance: LoomTheme = item.presentation.colors.isDark ? .dark : .light
        let environment = (context as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment {
            LoomUIContext(theme: appearance, localize: { $0 })
        }
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        weak var mount: ChatLoomHistoryTopicMount?
        let assets = ChatLoomDrawnServiceAssets(rowForKey: { key in key == 0 ? mount?.item : nil }, topicColor: {
            mount?.tint ?? $0.drawnTopicColor
        }, topicChanged: { row in
            guard let mount, mount.item === row else { return }
            mount.render()
        })
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.history.topic-separator", bundle: .module),
                                              environment: environment, account: context as AnyObject?, frame: frame,
                                              images: assets, layers: { element in
            guard let mount else { return nil }
            return ChatLoomDrawnService.hostedTopicEmoji(row: mount.item, source: element.style.image, size: element.frame.size, tint: mount.tint)
        }, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false, hostTextRegistry: registry) else { return nil }
        self.screen = screen
        self.registry = registry
        self.assets = assets
        self.item = item
        self.floating = floating
        self.hidden = hidden
        mount = self
        screen.forwardScroll(to: list.root)
        screen.onEvent = { [weak self] name, _ in
            guard let self, name == "topicPress", !self.hidden else { return }
            _ = self.item.accessibilityPerformPress()
        }
        view.autoresizingMask = []
        render()
    }

    func update(item: ChatLoomHistoryTopicItem, hidden: Bool) {
        if self.item !== item {
            self.item = item
            displayedLayout = nil
            spans = .list([])
            registry.unregister("label")
        }
        self.hidden = hidden
        render()
    }

    func slidePartner(from offset: CGFloat) {
        screen.handle("topicPartner", [.double(Double(offset))])
        view.updateNow()
    }

    func setHidden(_ hidden: Bool) {
        guard self.hidden != hidden else { return }
        self.hidden = hidden
        render()
    }

    func render() {
        let item = self.item
        let presentation = item.presentation
        screen.presentationOverride = presentation
        allowsBlur = !TelegramUtilsHooks.shared.isLite(.blur)
        let glass = floating && allowsBlur
        let layout = item.label(glass: glass) { [weak self, weak item] in
            guard let self, self.item === item else { return }
            self.render()
        }
        if let layout, displayedLayout?.lines.first !== layout.lines.first || paletteIdentity != view.theme.identity {
            displayedLayout = layout
            paletteIdentity = view.theme.identity
            let generation = registry.register("label", layout.withPaletteIdentity(view.theme.identity))
            spans = LoomHostText.spans(id: "label", generation: generation, text: layout.string as String)
        }

        let color = tint
        let icon: Value
        if item.kind == .forumTopic {
            icon = ChatLoomDrawnService.topicIconSource(item, key: 0, color: color, assets: assets)
        } else {
            let name = ChatLoomDrawnServiceAssets.name(.topicAvatar, key: 0, item: item)
            icon = .record(["image": .string(name)])
        }
        let size = view.bounds.size
        let label = item.accessibilityLabel ?? ""
        let next: Value = .record([
            "w": .double(size.width), "h": .double(size.height),
            "title": .string(label), "spans": spans,
            "text": .record(["w": .double(Double(layout?.size.width ?? 0)), "h": .double(Double(layout?.size.height ?? 0))]),
            "chevronColor": .string(ChatLoomTextBubble.color(color)), "icon": icon,
            "topic": .bool(item.kind == .forumTopic), "vertical": .bool(item.entry.additionalData.monoforumState == .vertical),
            "floating": .bool(floating), "hidden": .bool(hidden), "allowsBlur": .bool(allowsBlur),
            "serviceBlur": .bool(presentation.shouldBlurService), "dark": .bool(presentation.colors.isDark),
            "bubbled": .bool(presentation.bubbled), "wallpaper": .bool(presentation.backgroundMode.hasWallpaper),
            "serviceColor": .string(ChatLoomTextBubble.color(presentation.chatServiceItemColor)),
            "nativeGlass": .bool(System.liquidGlass), "systemDark": .bool(theme.colors.isDark),
            "glassColor": .string(ChatLoomTextBubble.color(presentation.colors.background)),
            "enabled": .bool(item.interaction != nil),
            "metrics": .record(LoomRecord(ChatLoomDrawnService.topicMetrics))
        ])
        guard next != published else { return }
        published = next
        view.publish("topic", next)
        view.updateNow()
    }
}
