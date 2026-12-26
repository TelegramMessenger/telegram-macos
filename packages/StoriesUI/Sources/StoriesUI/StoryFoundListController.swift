import Foundation
import AppAnalytics
import FeatureNavigation
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramEngineBackend
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

final class StorySearch: LoomAppDataHost, LoomBoundLibrary {
    private let context: any AccountContextProtocol, analytics: AnalyticsContext, presentation: TelegramPresentationTheme
    private var title: String?, coordinate: PlatformCoordinate?
    private let tiles: StoryTileImages, avatars: any LoomPeerAvatarSource
    private let list: SearchStoryListContext, lifetime = StorySourceLifetime()
    private weak var screen: LoomScreenController?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let source: SearchStoryListContext.Source = arguments.native("source"),
              let presentation: TelegramPresentationTheme = arguments.native("presentation") else { return nil }
        let thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: StoryTiles.TileThumbnails(thumbnails))
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
        switch source {
        case let .hashtag(peerId, hashtag):
            if let peerId { origin = origin.restricting(peerId: peerId) }
            title = hashtag
        case .mediaArea(.venue(_, let venue)): coordinate = PlatformCoordinate(latitude: venue.latitude, longitude: venue.longitude)
        case .mediaArea: break
        }
        let tiles = StoryTileImages(account: context.account, thumbnails: thumbnails, avatars: avatars)
        (self.context, self.presentation, analytics, self.tiles, self.avatars) = (context, presentation, origin, tiles, avatars)
        list = arguments.native("list") ?? SearchStoryListContext(account: context.account, source: source)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = LoomLibraries([LoomTelegramLibraries.storySearch])
        libraries.bindAction("storySearch.open") { [weak self] (id: String, _: LoomCall) in self?.open(id) }
        screen.environment = InputDataUIHooks.loomEnvironment(presentation) ?? screen.environment
        (screen.title, screen.libraries, screen.images) = (title, libraries, avatars)
        screen.media = { [coordinate, presentation] element, _ in
            guard element.style.image == "stories-search:map", let coordinate else { return nil }
            return storySearchMap(coordinate: coordinate, appearance: presentation.colors.appearance)
        }
        screen.state["coordinate"] = coordinate.map { .record(["latitude": .double($0.latitude), "longitude": .double($0.longitude)]) }
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        _ = screen.hostObject("storySearch") { self }
        screen.analyticsContext = analytics
        screen.hostModal?.analyticsContext = analytics
        if let coordinate { lifetime.requests = storyVenue(coordinate, screen: screen) }
    }

    func close() { lifetime.stop() }

    func observe(_: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let own = Value.string(String(context.peerId.toInt64()))
        return combineLatest(queue: .mainQueue(), list.state, HiddenChatsContext.context(for: context.account).visibility).start(next: { [tiles] page, visibility in
            update(["ready": true, "loading": .bool(page.isLoading), "hasCache": .bool(page.hasCache), "hasMore": .bool(page.loadMoreToken != nil),
                    "totalCount": .int(page.totalCount), "accountPeerId": own, "items": tiles.rows(page.items.filter { visibility.isVisible($0.id.peerId) })])
        }).dispose
    }

    func perform(_: LoomActionRequest, call _: LoomCall) { list.loadMore(completion: nil) }

    private func open(_ id: String) {
        guard let story = tiles.items[id]?.id else { return }
        let initial = StoryInitialIndex(peerId: story.peerId, id: story.id, messageId: nil, transitionSlot: { [weak view = screen?.loomView] peerId, _, storyId in
            guard let view, let storyId else { return nil }
            return StoryTiles.transitionSlot(view, peerId, storyId)
        })
        StoriesAppActions.showListStoryObserved(context, list, context.peerId, initial, analyticsContext: analytics)
    }
}

private func storyVenue(_ coordinate: PlatformCoordinate, screen: LoomScreenController) -> Disposable {
    weak var screen = screen
    var city: String?
    var street: String?
    var meters: Double?
    func publish() {
        screen?.set("venue", .record([
            "city": city.map(Value.string) ?? .null,
            "street": street.map(Value.string) ?? .null,
            "meters": meters.map(Value.double) ?? .null,
        ]))
    }

    let requests = DisposableSet()
    requests.add((FeatureNavigationHooks.requestUserLocation() |> deliverOnMainQueue).start(next: { result in
        if case let .success(location) = result {
            if let userCoordinate = PlatformCoordinate(latitude: location.latitude, longitude: location.longitude) {
                meters = coordinate.distance(to: userCoordinate)
            }
            publish()
        }
    }))
    requests.add(((StoriesHooks.reverseGeocodeCityStreet?(coordinate.latitude, coordinate.longitude) ?? .single((nil, nil))) |> deliverOnMainQueue).start(next: { mark in
        city = mark.city
        street = mark.street
        publish()
    }))
    return requests
}

private func storySearchMap(coordinate: PlatformCoordinate, appearance: PlatformAppearance) -> LoomHostProvider? {
    guard let map = Platform.current.makePreviewMap(showsPitchControl: false, showsBuildings: false), let host = map.host as? LoomHost else { return nil }
    return StorySearchMap(map, host: host, coordinate: coordinate, appearance: appearance)
}

private final class StorySearchMap: LoomHostedControl {
    private let map: PlatformPreviewMap

    init(_ map: PlatformPreviewMap, host: LoomHost, coordinate: PlatformCoordinate, appearance: PlatformAppearance) {
        self.map = map
        super.init(host)
        map.host.frame = CGRect(x: 0, y: 0, width: 350, height: 200)
        map.setAppearance(isDark: appearance == .dark)
        map.focus(coordinate, span: 0.005, animated: false)
        map.setPin(PlatformMapPin(.icon(PlatformImage(darkAppearance.icons[.locationMapPin]))), at: coordinate)
    }

    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        map.setAccessibilityLabel(element.style.accessibilityLabel)
    }
}
