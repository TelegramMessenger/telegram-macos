import AppKit
import AppAnalytics
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import MapKit
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import TelegramUtils
import LoomAppKit

func storySearchScreen(context: any AccountContextProtocol, source: SearchStoryListContext.Source, presentation: TelegramPresentationTheme, existingsContext: SearchStoryListContext? = nil, analyticsContext: AnalyticsContext? = nil) -> LoomScreenConfiguration? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    let avatars = LoomPeerAvatars.make(account: context.account, fallback: StoryTiles.TileThumbnails(thumbnails))
    var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let title: String?
    let coordinate: CLLocationCoordinate2D?
    switch source {
    case let .hashtag(peerId, hashtag):
        if let peerId {
            origin = origin.restricting(peerId: peerId)
        }
        title = hashtag
        coordinate = nil
    case .mediaArea(.venue(_, let venue)):
        title = nil
        coordinate = CLLocationCoordinate2D(latitude: venue.latitude, longitude: venue.longitude)
    case .mediaArea:
        title = nil
        coordinate = nil
    }

    let tiles = StoryTileImages(account: context.account, thumbnails: thumbnails, avatars: avatars)
    guard let search = StoriesHooks.shared.storySearch?(context, source, existingsContext, tiles.update) else { return nil }
    let lifetime = StorySourceLifetime(close: search.close)
    let media: LoomNativeControlFactory = { element, _ in
        guard element.style.image == "stories-search:map", let coordinate else { return nil }
        return StorySearchMap(coordinate: coordinate, appearance: presentation.appearance)
    }
    let state: [String: Value] = ["source": .string(search.key), "coordinate": coordinate.map {
        .record(["latitude": .double($0.latitude), "longitude": .double($0.longitude)])
    } ?? .null]
    let analytics = origin
    let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomScreenModal = { screen, interactions, size in
        screen.analyticsContext = analytics
        let modal = LoomScreenModal(screen, modalInteractions: interactions, size: size)
        modal.analyticsContext = analytics
        return modal
    }
    return LoomScreenConfiguration(environment: InputDataUIHooks.shared.loomEnvironment(presentation) ?? environment,
        title: title, state: state, media: media, images: avatars, modal: modal, onClose: { lifetime.stop() }, configure: { controller in
        guard let screen = (controller as? LoomScreenModal)?.screen else { return }
        if let coordinate {
            lifetime.requests = storyVenue(coordinate, screen: screen)
        }
        screen.onPublish = { [weak screen] value in
            guard let id = value.asString, let story = tiles.items[id]?.id else { return }
            let view = screen?.loomView
            let initial = StoryInitialIndex(peerId: story.peerId, id: story.id, messageId: nil, transitionSlot: { [weak view] peerId, _, storyId in
                guard let view, let storyId else { return nil }
                return StoryTiles.transitionSlot(view, peerId, storyId)
            })
            StoriesAppActions.showListStoryObserved(context, search.list, context.peerId, initial, analyticsContext: analytics)
        }
    })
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

private final class StorySearchMap: NSObject, LoomNativeControl, MKMapViewDelegate {
    private let map = MKMapView(frame: NSRect(x: 0, y: 0, width: 350, height: 200))
    private let pin = MKPointAnnotation()

    var view: NSView { map }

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
