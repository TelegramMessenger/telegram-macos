import Foundation
import PlatformServices
import TelegramCore
import Postbox
import SwiftSignalKit
import LoomUI; import FoundationUtils
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaImages
import TelegramMedia


class MGalleryPeerPhotoItem: MGalleryItem {
    let media: TelegramMediaImage

    override init(_ context: any AccountContextProtocol, _ entry: GalleryEntry, _ pagerSize: NSSize) {
        self.media = entry.photo!
        super.init(context, entry, pagerSize)
        if let publicPhoto = entry.publicPhoto, let peer = entry.peer as? TelegramUser {
            self.publicPhoto = .init(image: publicPhoto, peer: peer)
        }
    }

    private var displayRepresentation: TelegramMediaImageRepresentation? {
        media.representationForDisplayAtSize(PixelDimensions(1280, 1280))
    }

    override var sizeValue: NSSize { displayRepresentation?.dimensions.size.fitted(pagerSize) ?? NSZeroSize }
    func smallestValue(for size: NSSize) -> NSSize { displayRepresentation?.dimensions.size.fitted(size) ?? pagerSize }

    override var status: Signal<MediaResourceStatus, NoError> {
        displayRepresentation.map { context.account.postbox.mediaBox.resourceStatus($0.resource) } ?? .never()
    }

    override func releaseResources() { releaseRequestedImage() }

    override func request(immediately: Bool) {
        guard !hasRequested else { return }
        hasRequested = true

        let context = self.context
        let media = self.media
        let entry = self.entry
        let magnify = self.magnify.get()

        let sizeValue: Signal<NSSize, NoError> = size.get() |> mapToSignal { size in
            magnify |> take(1) |> map { magnify in
                NSMakeSize(floorToScreenPixels(System.backingScale, size.width / magnify), floorToScreenPixels(System.backingScale, size.height / magnify))
            }
        } |> distinctUntilChanged(isEqual: ==)

        let result = combineLatest(sizeValue, rotate.get()) |> mapToSignal { [weak self] size, orientation -> Signal<(NSSize, GalleryTurn?), NoError> in
            guard let self else { return .complete() }
            var newSize = self.smallestValue(for: size)
            if orientation?.isQuarterTurn == true { newSize = NSMakeSize(newSize.height, newSize.width) }
            return .single((newSize, orientation))
        } |> mapToSignal { [weak self] size, orientation -> Signal<GPreviewValue, NoError> in
            chatGalleryPhoto(account: context.account, imageReference: entry.reference(for: media), toRepresentationSize: NSMakeSize(1280, 1280), peer: entry.peer, scale: System.backingScale, synchronousLoad: true)
                |> deliverOn(graphicsThreadPool)
                |> map { [weak self] transform in
                    let image = transform(TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size))
                    return self?.orientedPreview(image, orientation: orientation, size: nil, preserveNilOrientation: false) ?? .image(nil, nil)
                }
        }

        if let representation = displayRepresentation {
            bindResourcePath(representation.resource, extension: kMediaImageExt)
        }
        image.set(result |> deliverOnMainQueue)
        fetch()
    }

    override func export(for window: PlatformWindow) -> MediaExport? {
        displayRepresentation.map { _ in
            MediaExport(entry.peerPhotoResource(), location: entry.resourceUserLocation, from: context.account.postbox, for: window)
        }
    }

    override func fetch() {
        fetching.set(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: entry.resourceUserLocation, userContentType: .image, reference: entry.peerPhotoResource()).start())
    }
}
