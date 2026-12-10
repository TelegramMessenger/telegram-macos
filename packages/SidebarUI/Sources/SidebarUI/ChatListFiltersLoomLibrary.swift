import ModalAlerts
import Cocoa
import InAppSettings
import HiddenChatHooks
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum ChatListFiltersLoomLibrary {
    static func controlEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        base.derived {
            var context = base.refresh()
            let makeControl = context.makeNativeControl
            context.makeNativeControl = { element, changed in
                let control = makeControl?(element, changed)
                if element.parent?.style.id == "tags", let switchView = control?.view as? SwitchView {
                    switchView.autoswitch = false
                }
                return control
            }
            return context
        }
    }

    static func make(context: any AccountContextProtocol, environment: SidebarUIEnvironment, images: ChatListFiltersImages) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.folders, LoomTelegramLibraries.ui])
        libraries.useFullHeaderConfirmations(fallbackWindow: context.window)
        let store = ChatListFiltersStore(context: context, environment: environment, images: images)
        libraries.implementSource("folders.list") { _, _, update in
            store.subscribe(update)
        }
        libraries.implementAction("folders.open") { args, _ in
            guard let filter = args.first.flatMap({ store.filter($0) }) else { return }
            performFilterMenuAction(.edit, filter: filter, context: context, environment: environment)
        }
        libraries.implementAction("folders.create") { _, _ in
            let ids = store.filters.map { $0.sidebarId }
            if let controller = ChatListFilterController(context: context, environment: environment, filter: ChatListFilter.new(excludeIds: ids), isNew: true) {
                context.bindings.rootNavigation().push(controller)
            }
        }
        libraries.implementAction("folders.limitReached") { _, _ in
            environment.showPremiumLimit(.folders)
        }
        libraries.implementAction("folders.addRecommended") { args, _ in
            guard let index = args.first?.asInt, let featured = store.suggested(at: index) else { return }
            _ = context.engine.peers.updateChatListFiltersInteractively({ filters in
                var filters = filters
                let new = ChatListFilter.new(excludeIds: filters.map { $0.sidebarId }).withUpdatedData(featured.data).withUpdatedTitle(featured.title)
                filters.append(new)
                return filters
            }).start()
        }
        libraries.implementAction("folders.move") { args, _ in
            guard args.count == 2, let from = args[0].asInt, let to = args[1].asInt, from != to else { return }
            let offset = context.isPremium ? 0 : 1
            _ = context.engine.peers.updateChatListFiltersInteractively({ filters in
                let count = filters.count
                guard from + offset < count, to + offset < count else { return filters }
                return sidebarReorderedFilters(filters, from: from, to: to, rangeLocation: 0, offset: offset)
            }).start()
        }
        libraries.implementAction("folders.setSidebar") { args, _ in
            let on = args.first?.isTruthy == true
            _ = updateChatListFolderSettings(context.account.postbox, {
                $0.withUpdatedSidebar(on).withUpdatedSidebarInteracted(true)
            }).start()
        }
        libraries.implementAction("folders.setTags") { args, _ in
            context.engine.peers.updateChatListFiltersDisplayTags(isEnabled: args.first?.isTruthy == true)
        }
        libraries.implementAction("folders.tagsPremium") { _, _ in
            showModalText(for: context.window, text: L.chatList.folderPremiumAlert, button: L.alert.learnMore, callback: { _ in
                environment.showFolderTagsPremium()
            })
        }
        libraries.implementAction("folders.addChats") { args, _ in
            guard let filter = args.first.flatMap({ store.filter($0) }) else { return }
            performFilterMenuAction(.addChats, filter: filter, context: context, environment: environment)
        }
        libraries.implementAction("folders.share") { args, _ in
            guard let filter = args.first.flatMap({ store.filter($0) }) else { return }
            performFilterMenuAction(.share, filter: filter, context: context, environment: environment)
        }
        libraries.implementAction("folders.deleteShared") { args, _ in
            guard let filter = args.first.flatMap({ store.filter($0) }) else { return }
            environment.deleteSharedFolder(filter)
        }
        libraries.implementAction("folders.remove") { args, _ in
            guard let id = args.first.flatMap({ Int32($0.text) }) else { return }
            _ = context.engine.peers.updateChatListFiltersInteractively({ filters in
                var filters = filters
                filters.removeAll(where: { $0.sidebarId == id })
                return filters
            }).start()
        }
        return libraries
    }

    static func spans(_ text: String, _ entities: [MessageTextEntity]) -> Value {
        let string = text as NSString
        var cuts: Set<Int> = [0, string.length]
        var emoji: [(range: Range<Int>, fileId: Int64)] = []
        for entity in entities {
            guard case let .CustomEmoji(_, fileId) = entity.type else { continue }
            let range = max(0, entity.range.lowerBound) ..< min(string.length, entity.range.upperBound)
            guard !range.isEmpty else { continue }
            emoji.append((range, fileId))
            cuts.insert(range.lowerBound)
            cuts.insert(range.upperBound)
        }
        let points = cuts.sorted()
        var out: [Value] = []
        for (from, to) in zip(points, points.dropFirst()) where to > from {
            var span: [String: Value] = ["text": .string(string.substring(with: NSRange(location: from, length: to - from)))]
            if let mark = emoji.first(where: { $0.range.lowerBound <= from && to <= $0.range.upperBound }) {
                span["emoji"] = .string("\(mark.fileId)")
            }
            out.append(.record(span))
        }
        return .list(Array(out.prefix(LoomSpans.maxSpans)))
    }
}

private final class ChatListFiltersStore {
    private let context: any AccountContextProtocol
    private let environment: SidebarUIEnvironment
    private let images: ChatListFiltersImages
    private var disposable: Disposable?
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextId = 0
    private var last: Value
    private(set) var filters: [ChatListFilter] = []
    private var featured: [ChatListFeaturedFilter] = []

    init(context: any AccountContextProtocol, environment: SidebarUIEnvironment, images: ChatListFiltersImages) {
        self.context = context
        self.environment = environment
        self.images = images
        let premium = context.isPremium
        self.last = .record([
            "ready": .bool(false),
            "premium": .bool(premium),
            "limit": .int(premium ? environment.limits.dialog_filters_limit_premium : environment.limits.dialog_filters_limit_default),
            "maxLimit": .int(environment.limits.dialog_filters_limit_premium),
            "sidebar": .bool(false),
            "showTags": .bool(false),
            "filters": .list([]),
            "suggested": .list([]),
            "thumbTop": .string(""),
            "thumbLeft": .string(""),
            "thumbWidth": .int(0),
            "thumbHeight": .int(0),
        ])
    }

    deinit {
        disposable?.dispose()
    }

    func filter(_ id: Value) -> ChatListFilter? {
        let id = Int32(id.text)
        return filters.first { $0.sidebarId == id }
    }

    func suggested(at index: Int) -> ChatListFeaturedFilter? {
        featured.indices.contains(index) ? featured[index] : nil
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextId
        nextId += 1
        subscribers[id] = update
        update(last)
        if disposable == nil { start() }
        return { [weak self] in
            self?.subscribers[id] = nil
            if self?.subscribers.isEmpty == true {
                self?.disposable?.dispose()
                self?.disposable = nil
            }
        }
    }

    private func start() {
        let context = self.context
        let environment = self.environment
        let counted = combineLatest(
            chatListFilterPreferences(engine: context.engine) |> distinctUntilChanged,
            environment.filterPredicates,
            FeatureHiddenChatsHooks.context(for: context.account).visibility
        ) |> mapToSignal { filters, predicateForFilter, visibility -> Signal<([(ChatListFilter, Int)], Bool), NoError> in
            return context.account.postbox.transaction { transaction -> ([(ChatListFilter, Int)], Bool) in
                return (filters.list.map { filter -> (ChatListFilter, Int) in
                    let counted = visibility.isPrivate ? filter : (visibility.apply(to: filter) ?? filter)
                    if let predicate = predicateForFilter(counted) {
                        return (filter, transaction.getChatCountMatchingPredicate(predicate))
                    } else {
                        return (filter, 0)
                    }
                }, filters.sidebar)
            }
        }
        let suggested: Signal<ChatListFiltersFeaturedState?, NoError> = context.account.postbox.preferencesView(keys: [PreferencesKeys.chatListFiltersFeaturedState]) |> map { view in
            return view.values[PreferencesKeys.chatListFiltersFeaturedState]?.get(ChatListFiltersFeaturedState.self)
        }
        let showTags = context.engine.data.subscribe(TelegramEngine.EngineData.Item.ChatList.FiltersDisplayTags())
        disposable = (combineLatest(queue: .mainQueue(), appearanceSignal, counted, suggested, showTags)).start(next: { [weak self] appearance, counted, suggested, showTags in
            self?.images.use(appearance.presentation)
            self?.publish(counted: counted.0, sidebar: counted.1, suggested: suggested, showTags: showTags)
        })
    }

    private func publish(counted: [(ChatListFilter, Int)], sidebar: Bool, suggested: ChatListFiltersFeaturedState?, showTags: Bool) {
        let premium = context.isPremium
        filters = counted.map { $0.0 }
        let visible = counted.filter { premium || !$0.0.isAllChats }
        let rows: [Value] = visible.map { filter, count in
            let icon = images.icon(FolderIcon(filter))
            let title = filter.customTitle
            var tag: (name: String, width: Int, height: Int)? = nil
            if case let .filter(_, _, _, data) = filter {
                tag = images.tag(color: showTags ? data.color.map { Int($0.rawValue) } : nil, shared: data.isShared)
            }
            return .record([
                "id": .string("\(filter.sidebarId)"),
                "all": .bool(filter.isAllChats),
                "title": title.map { .string($0.text) } ?? .null,
                "spans": title.map { ChatListFiltersLoomLibrary.spans($0.text, $0.entities) } ?? .list([]),
                "icon": .string(icon.name),
                "iconWidth": .int(icon.width),
                "count": .int(count),
                "tag": .string(tag?.name ?? ""),
                "tagWidth": .int(tag?.width ?? 0),
                "tagHeight": .int(tag?.height ?? 0),
                "shared": .bool(filter.data?.isShared == true),
            ])
        }
        featured = []
        if let suggested = suggested, visible.count < 10 {
            featured = suggested.filters.filter { value in counted.first(where: { $0.0.data == value.data }) == nil }
        }
        let thumbs = images.visibility()
        last = .record([
            "ready": .bool(true),
            "premium": .bool(premium),
            "limit": .int(premium ? environment.limits.dialog_filters_limit_premium : environment.limits.dialog_filters_limit_default),
            "maxLimit": .int(environment.limits.dialog_filters_limit_premium),
            "sidebar": .bool(sidebar),
            "showTags": .bool(showTags),
            "filters": .list(rows),
            "suggested": .list(featured.enumerated().map { index, value in
                .record(["index": .int(index), "title": .string(value.title.text), "text": .string(value.description)])
            }),
            "thumbTop": .string(thumbs.top),
            "thumbLeft": .string(thumbs.left),
            "thumbWidth": .int(thumbs.width),
            "thumbHeight": .int(thumbs.height),
        ])
        for update in subscribers.values { update(last) }
    }
}

final class ChatListFiltersImages: LoomImageSource {
    private let environment: SidebarUIEnvironment
    private let fallback: LoomImageSource?
    private var cache: [String: CGImage] = [:]
    private var generation = 0
    private weak var presentation: TelegramPresentationTheme?

    init(environment: SidebarUIEnvironment, fallback: LoomImageSource?) {
        self.environment = environment
        self.fallback = fallback
    }

    func use(_ presentation: TelegramPresentationTheme) {
        guard presentation !== self.presentation else { return }
        self.presentation = presentation
        generation += 1
        cache.removeAll()
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("folders:") || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix("folders:") && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !name.hasPrefix("folders:"), let fallback = fallback else { return loadImage(name, size: size, scale: scale, update: update) }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("folders:") else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        update(cache[name] ?? make(name), false)
        return nil
    }

    func icon(_ icon: FolderIcon) -> (name: String, width: Int) {
        let name = "folders:icon:\(generation):" + icon.emoticon.iconName
        let image = cache[name] ?? icon.icon(for: .settings, image: environment.folderImage)
        cache[name] = image
        return (name, Int(image.backingSize.width))
    }

    func tag(color: Int?, shared: Bool) -> (name: String, width: Int, height: Int)? {
        guard color != nil || shared else { return nil }
        let name = "folders:tag:\(generation):\(color.map { "\($0)" } ?? "none"):\(shared ? 1 : 0)"
        let image = cache[name] ?? makeTag(color: color, shared: shared)
        cache[name] = image
        return (name, Int(image.backingSize.width), Int(image.backingSize.height))
    }

    func visibility() -> (top: String, left: String, width: Int, height: Int) {
        let top = "folders:visTop:\(generation)", left = "folders:visLeft:\(generation)"
        let image = cache[top] ?? make(top)
        return (top, left, Int(image?.backingSize.width ?? 0), Int(image?.backingSize.height ?? 0))
    }

    private func make(_ name: String) -> CGImage? {
        let image: CGImage?
        switch name.split(separator: ":").dropFirst().first ?? "" {
        case "visTop":
            image = thumb(environment.image(.tabsselectTopGray).precomposed(theme.colors.grayIcon.withAlphaComponent(0.8)), environment.image(.tabsselectTopSystemcol).precomposed(theme.colors.accent))
        case "visLeft":
            image = thumb(environment.image(.tabsselectLeftGray).precomposed(theme.colors.grayIcon.withAlphaComponent(0.8)), environment.image(.tabsselectLeftSystemcol).precomposed(theme.colors.accent))
        default:
            image = nil
        }
        cache[name] = image
        return image
    }

    private func thumb(_ basic: CGImage, _ active: CGImage) -> CGImage {
        generateImage(basic.backingSize, contextGenerator: { size, ctx in
            let rect = NSMakeRect(0, 0, size.width, size.height)
            ctx.clear(rect)
            ctx.draw(basic, in: rect)
            ctx.draw(active, in: rect)
        })!
    }

    private func makeTag(color: Int?, shared: Bool) -> CGImage {
        let sharedImage = environment.image(.iconSharedFolder).precomposed(theme.colors.grayText.withAlphaComponent(0.8))
        guard let color = color else { return sharedImage }
        let colors = (0 ..< 7).map { theme.colors.peerColors($0).bottom }
        let dot = generateImage(NSMakeSize(20, 20), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(colors[abs(color) % colors.count].cgColor)
            ctx.fillEllipse(in: size.bounds)
        })!
        guard shared else { return dot }
        return generateImage(NSMakeSize(20 + 3 + sharedImage.backingSize.width, 20), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            var rect = size.bounds.focus(sharedImage.backingSize)
            rect.origin.x = 0
            ctx.draw(sharedImage, in: rect)
            var rect2 = size.bounds.focus(dot.backingSize)
            rect2.origin.x = rect.maxX + 3
            ctx.draw(dot, in: rect2)
        })!
    }
}
