import Foundation
import AppAnalytics
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import MapKit
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

final class StorySearch: LoomBoundLibrary {
    private let context: any AccountContextProtocol, analytics: AnalyticsContext, presentation: TelegramPresentationTheme
    private var title: String?, coordinate: CLLocationCoordinate2D?
    private let tiles: StoryTileImages, avatars: any LoomPeerAvatarSource
    private let search: (key: String, list: SearchStoryListContext, close: () -> Void)
    private let lifetime: StorySourceLifetime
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
        case .mediaArea(.venue(_, let venue)): coordinate = CLLocationCoordinate2D(latitude: venue.latitude, longitude: venue.longitude)
        case .mediaArea: break
        }
        let tiles = StoryTileImages(account: context.account, thumbnails: thumbnails, avatars: avatars)
        guard let search = StoriesHooks.shared.storySearch?(context, source, arguments.native("list"), tiles.update) else { return nil }
        (self.context, self.presentation, analytics, self.tiles, self.avatars) = (context, presentation, origin, tiles, avatars)
        (self.search, lifetime) = (search, StorySourceLifetime(close: search.close))
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = LoomLibraries([LoomTelegramLibraries.storySearch])
        libraries.bindAction("storySearch.open") { [weak self] (id: String, _: LoomCall) in self?.open(id) }
        screen.environment = InputDataUIHooks.shared.loomEnvironment(presentation) ?? screen.environment
        (screen.title, screen.libraries, screen.images) = (title, libraries, avatars)
        screen.media = { [coordinate, presentation] element, _ in
            guard element.style.image == "stories-search:map", let coordinate else { return nil }
            return StorySearchMap(coordinate: coordinate, appearance: presentation.colors.appearance.nsAppearance)
        }
        screen.state["source"] = .string(search.key)
        screen.state["coordinate"] = coordinate.map { .record(["latitude": .double($0.latitude), "longitude": .double($0.longitude)]) }
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.analyticsContext = analytics
        screen.hostModal?.analyticsContext = analytics
        if let coordinate { lifetime.requests = storyVenue(coordinate, screen: screen) }
    }

    func close() { lifetime.stop() }

    private func open(_ id: String) {
        guard let story = tiles.items[id]?.id else { return }
        let initial = StoryInitialIndex(peerId: story.peerId, id: story.id, messageId: nil, transitionSlot: { [weak view = screen?.loomView] peerId, _, storyId in
            guard let view, let storyId else { return nil }
            return StoryTiles.transitionSlot(view, peerId, storyId)
        })
        StoriesAppActions.showListStoryObserved(context, search.list, context.peerId, initial, analyticsContext: analytics)
    }
}

private func storyVenue(_ coordinate: CLLocationCoordinate2D, screen: LoomScreenController) -> Disposable {
    weak var screen = screen
    let place = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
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
    requests.add((FeatureNavigationHooks.shared.requestUserLocation() |> deliverOnMainQueue).start(next: { result in
        if case let .success(location) = result {
            meters = place.distance(from: CLLocation(latitude: location.latitude, longitude: location.longitude))
            publish()
        }
    }))
    requests.add(((StoriesHooks.shared.reverseGeocodeCityStreet?(coordinate.latitude, coordinate.longitude) ?? .single((nil, nil))) |> deliverOnMainQueue).start(next: { mark in
        city = mark.city
        street = mark.street
        publish()
    }))
    return requests
}

private final class StorySearchMap: NSObject, LoomHostProvider, MKMapViewDelegate {
    private let map = MKMapView(frame: NSRect(x: 0, y: 0, width: 350, height: 200))
    private let pin = MKPointAnnotation()

    var nativeHost: LoomHost { map }

    init(coordinate: CLLocationCoordinate2D, appearance: NSAppearance?) {
        super.init()
        pin.coordinate = coordinate
        map.appearance = appearance
        map.showsBuildings = false
        map.showsUserLocation = true
        map.showsZoomControls = true
        StoriesHooks.shared.configureLocationPinMap?(map, coordinate)
        map.delegate = self
        map.addAnnotation(pin)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        map.setAccessibilityLabel(element.style.accessibilityLabel)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard annotation === pin else { return nil }
        return StoriesHooks.shared.dequeueLocationPinView?(mapView, annotation)
    }
}
