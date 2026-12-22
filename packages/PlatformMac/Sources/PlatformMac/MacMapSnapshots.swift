import MapKit
import PlatformServices

public extension MacPlatform {
    var mapSnapshots: PlatformMapSnapshots { MacMapSnapshots.shared }
}

final class MacMapSnapshots: PlatformMapSnapshots {
    static let shared = MacMapSnapshots()

    func jpeg(_ request: PlatformMapSnapshotRequest, completion: @escaping (Data?) -> Void) -> PlatformObservation {
        let snapshotter = MKMapSnapshotter(options: Self.options(for: request))
        snapshotter.start(with: DispatchQueue.global()) { snapshot, _ in
            completion(snapshot.flatMap { Self.jpegData($0.image) })
        }
        return PlatformBlockObservation { snapshotter.cancel() }
    }

    static func options(for request: PlatformMapSnapshotRequest) -> MKMapSnapshotter.Options {
        let options = MKMapSnapshotter.Options()
        let center = CLLocationCoordinate2DMake(request.latitude, request.longitude)
        options.region = MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: request.span, longitudeDelta: request.span))
        options.mapType = .standard
        options.showsPointsOfInterest = false
        options.showsBuildings = true
        options.size = request.size
        return options
    }

    static func jpegData(_ image: NSImage) -> Data? {
        let bitmap: NSBitmapImageRep
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            bitmap = NSBitmapImageRep(cgImage: cgImage)
        } else if let tiff = image.tiffRepresentation, let representation = NSBitmapImageRep(data: tiff) {
            bitmap = representation
        } else {
            return nil
        }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }
}
