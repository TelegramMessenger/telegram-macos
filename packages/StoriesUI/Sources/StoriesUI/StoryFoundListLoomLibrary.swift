import AppKit
import AppAnalytics
import FoundationUtils
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import MapKit
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum StoryFoundListLoomLibrary {
    public static func make(context: any AccountContextProtocol, source: SearchStoryListContext.Source, presentation: TelegramPresentationTheme, existingContext: (any StoryListContext)?, analyticsContext: AnalyticsContext? = nil) -> (title: String?, state: [String: Value], libraries: LoomLibraries, media: LoomNativeControlFactory, images: LoomImageSource, modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController) {
        let libraries = LoomLibraries([LoomTelegramLibraries.storySearch])
        let thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let avatars = LoomPeerAvatars(account: context.account, fallback: TileThumbnails(thumbnails))
        let list = existingContext ?? SearchStoryListContext(account: context.account, source: source)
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

        var ids: [String: StoryId] = [:]
        libraries.implementSource("storySearch.results") { _, call, update in
            let disposable = (list.state |> deliverOnMainQueue).start(next: { page in
                var keys: [String: StoryId] = [:]
                var peers: [PeerId: Peer] = [:]
                var images: [String: LoomMediaImages.Item] = [:]
                let items: [Value] = page.items.compactMap { item in
                    guard let peer = item.peer?._asPeer(), peer.id == item.id.peerId, let reference = PeerReference(peer) else { return nil }
                    let id = key(item.id.peerId, item.id.id)
                    guard keys.updateValue(item.id, forKey: id) == nil else { return nil }
                    peers[peer.id] = peer
                    let media = item.storyItem.media._asMedia()
                    let file = media as? TelegramMediaFile
                    let image = media as? TelegramMediaImage
                    images[id] = thumbnail(account: context.account, storyId: item.storyItem.id, peer: reference, image: image, file: file)
                    let seen = item.storyItem.views?.seenCount
                    let duration = file.map { Int($0.videoDuration) }
                    return .record([
                        "id": .string(id),
                        "thumbnail": images[id] == nil ? .null : .string(TileThumbnails.prefix + id),
                        "avatar": .string(LoomPeerAvatars.name(peer.id)),
                        "author": .string(peer.displayTitle),
                        "date": .string(stringForFullDate(timestamp: item.storyItem.timestamp)),
                        "duration": duration.map(Value.int) ?? .null,
                        "streamable": .bool(file?.isStreamable ?? false),
                        "durationSpeech": .string(duration.map(spokenDuration) ?? ""),
                        "views": seen.map(Value.int) ?? .null,
                        "viewsText": seen.map { .string($0.prettyNumber) } ?? .null,
                        "privacy": peer.id == context.peerId ? privacyIcon(item.storyItem.privacy) : .null,
                        "livePhoto": .bool(image?.video != nil),
                    ])
                }
                thumbnails.remove(ids.keys.filter { images[$0] == nil })
                ids = keys
                thumbnails.update(images)
                avatars.update(Array(peers.values))
                update(.record([
                    "ready": .bool(true),
                    "loading": .bool(page.isLoading),
                    "hasCache": .bool(page.hasCache),
                    "hasMore": .bool(page.loadMoreToken != nil),
                    "totalCount": .int(page.totalCount),
                    "items": .list(items),
                ]))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("storySearch.venueDetails") { _, _, update in
            guard let coordinate else { return {} }
            let place = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            var city: String?
            var street: String?
            var distance: String?
            func publish() {
                update(.record([
                    "city": city.map(Value.string) ?? .null,
                    "street": street.map(Value.string) ?? .null,
                    "distance": distance.map(Value.string) ?? .null,
                ]))
            }

            let requests = DisposableSet()
            requests.add((FeatureNavigationHooks.shared.requestUserLocation() |> deliverOnMainQueue).start(next: { result in
                if case let .success(location) = result {
                    distance = stringForDistance(distance: place.distance(from: location))
                    publish()
                }
            }))
            requests.add(((StoriesHooks.shared.reverseGeocodeCityStreet?(coordinate.latitude, coordinate.longitude) ?? .single((nil, nil))) |> deliverOnMainQueue).start(next: { mark in
                city = mark.city
                street = mark.street
                publish()
            }))
            return { requests.dispose() }
        }

        libraries.implementAction("storySearch.loadMore") { _, _ in
            list.loadMore(completion: nil)
        }
        libraries.implementAction("storySearch.open") { args, call in
            guard let id = args.first?.asString, let story = ids[id] else { return }
            let view = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0)?.loomView }
            let initial = StoryInitialIndex(peerId: story.peerId, id: story.id, messageId: nil, takeControl: { [weak view] peerId, _, storyId in
                guard let view, let storyId else { return nil }
                let id = key(peerId, storyId)
                if let source = view.interactionView(id: id), StoryMorphEndpoint.visibleFraction(of: source) >= 0.5 {
                    return source
                }
                _ = view.reveal(id: id, animated: false, flash: false)
                return view.interactionView(id: id)
            })
            StoriesAppActions.showListStoryObserved(context, list, context.peerId, initial, analyticsContext: origin)
        }

        let media: LoomNativeControlFactory = { element, _ in
            guard element.style.image == "stories-search:map", let coordinate else { return nil }
            return StorySearchMap(coordinate: coordinate, appearance: presentation.appearance)
        }
        let state: [String: Value] = ["coordinate": coordinate.map {
            .record(["latitude": .double($0.latitude), "longitude": .double($0.longitude)])
        } ?? .null]
        let analytics = origin
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, size in
            screen.analyticsContext = analytics
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            modal.analyticsContext = analytics
            return modal
        }
        return (title, state, libraries, media, avatars, modal)
    }

    private static func key(_ peerId: PeerId, _ storyId: Int32) -> String {
        LoomMediaImages.key(MessageId(peerId: peerId, namespace: 0, id: storyId))
    }

    final class TileThumbnails: LoomImageSource {
        static let prefix = "storyTile:"
        private let media: LoomMediaImages

        init(_ media: LoomMediaImages) {
            self.media = media
        }

        func handles(_ name: String) -> Bool {
            name.hasPrefix(Self.prefix) || media.handles(name)
        }

        func appliesTransforms(_ name: String) -> Bool {
            name.hasPrefix(Self.prefix) || media.appliesTransforms(name)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            guard name.hasPrefix(Self.prefix) else {
                return media.appliesTransforms(name) ? media.loadImage(name, size: size, scale: scale, options: options, update: update) : media.loadImage(name, size: size, scale: scale, update: update)
            }
            var fill = options
            fill.contentMode = "fill"
            return media.loadImage(LoomMediaImages.name(String(name.dropFirst(Self.prefix.count))), size: CGSize(width: size.width + 1, height: size.height), scale: scale, options: fill, update: update)
        }
    }

    static func thumbnail(account: Account, storyId: Int32, peer: PeerReference, image: TelegramMediaImage?, file: TelegramMediaFile?) -> LoomMediaImages.Item? {
        if let image, let dimensions = largestImageRepresentation(image.representations)?.dimensions.size {
            let reference = ImageMediaReference.story(peer: peer, id: storyId, media: image)
            return .init(media: image, dimensions: dimensions) { scale in
                mediaGridMessagePhoto(account: account, imageReference: reference, scale: scale)
            }
        }
        if let file {
            let dimensions = file.previewRepresentations.last?.dimensions.size ?? file.imageSize
            if file.previewRepresentations.isEmpty {
                let image = TelegramMediaImage(imageId: file.fileId, representations: [], immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
                let reference = ImageMediaReference.story(peer: peer, id: storyId, media: image)
                return .init(media: image, dimensions: dimensions) { scale in
                    mediaGridMessagePhoto(account: account, imageReference: reference, scale: scale)
                }
            }
            let reference = FileMediaReference.story(peer: peer, id: storyId, media: file)
            return .init(media: file, dimensions: dimensions) { scale in
                chatMessageVideo(account: account, fileReference: reference, scale: scale)
            }
        }
        return nil
    }

    private static func spokenDuration(_ seconds: Int) -> String {
        guard seconds >= 1 else { return "" }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
        formatter.unitsStyle = .full
        return formatter.string(from: TimeInterval(seconds)) ?? ""
    }

    private static func privacyIcon(_ privacy: EngineStoryPrivacy?) -> Value {
        guard let privacy else { return .null }
        switch privacy.base {
        case .closeFriends: return .string("icon.storySearchCloseFriends")
        case .contacts: return .string("icon.storySearchContacts")
        case .nobody: return .string("icon.storySearchSelectedContacts")
        case .everyone: return .string("")
        }
    }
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
