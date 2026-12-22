import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

struct MapSnapshotMediaResourceId {
    let latitude: Double
    let longitude: Double
    let width: Int32
    let height: Int32
    let zoom: Int32
    var uniqueId: String {
        return "map-\(latitude)-\(longitude)-\(width)x\(height)-\(zoom)"
    }
}

public class MapSnapshotMediaResource: TelegramMediaResource {
    public let latitude: Double
    public let longitude: Double
    public let width: Int32
    public let height: Int32
    public let zoom: Int32
    public init(latitude: Double, longitude: Double, width: Int32, height: Int32, zoom: Int32) {
        self.latitude = latitude
        self.longitude = longitude
        self.width = width
        self.height = height
        self.zoom = zoom
    }
    
    public var size: Int64? {
        return nil
    }
    
    public required init(decoder: PostboxDecoder) {
        self.latitude = decoder.decodeDoubleForKey("lt", orElse: 0.0)
        self.longitude = decoder.decodeDoubleForKey("ln", orElse: 0.0)
        self.width = decoder.decodeInt32ForKey("w", orElse: 0)
        self.height = decoder.decodeInt32ForKey("h", orElse: 0)
        self.zoom = decoder.decodeInt32ForKey("z", orElse: 15)

    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeDouble(self.latitude, forKey: "lt")
        encoder.encodeDouble(self.longitude, forKey: "ln")
        encoder.encodeInt32(self.width, forKey: "w")
        encoder.encodeInt32(self.height, forKey: "h")
        encoder.encodeInt32(self.zoom, forKey: "z")
    }
    
    public var id: MediaResourceId {
        return .init(MapSnapshotMediaResourceId(latitude: self.latitude, longitude: self.longitude, width: self.width, height: self.height, zoom: self.zoom).uniqueId)
    }
    
    public func isEqual(to: MediaResource) -> Bool {
        if let to = to as? MapSnapshotMediaResource {
            return self.latitude == to.latitude && self.longitude == to.longitude && self.width == to.width && self.height == to.height && self.zoom == to.zoom
        } else {
            return false
        }
    }
}

public final class MapSnapshotMediaResourceRepresentation: CachedMediaResourceRepresentation {
    public let keepDuration: CachedMediaRepresentationKeepDuration = .shortLived
    
    public var uniqueId: String {
        return "cached"
    }
    
    public init() {
    }
    
    public func isEqual(to: CachedMediaResourceRepresentation) -> Bool {
        if let _ = to as? MapSnapshotMediaResourceRepresentation {
            return true
        } else {
            return false
        }
    }
}

extension MapSnapshotMediaResource {
    var snapshotRequest: PlatformMapSnapshotRequest? {
        guard width > 0, height > 0, zoom >= 0, (-90...90).contains(latitude) else { return nil }
        let sine = sin(latitude * .pi / 180)
        guard abs(sine) < 1 else { return nil }
        let origin = 268435456.0
        let radius = origin / .pi
        let y = round(origin - radius * log((1 + sine) / (1 - sine)) / 2)
        let offset = Double(-10 << (21 - Int(zoom)))
        let center = (.pi / 2 - 2 * atan(exp((y + offset - origin) / radius))) * 180 / .pi
        let size = CGSize(width: CGFloat(width) + 1, height: CGFloat(height) + 24)
        return PlatformMapSnapshotRequest(latitude: center, longitude: longitude, span: 0.003, size: size)
    }
}

func fetchMapSnapshotResource(
    resource: MapSnapshotMediaResource,
    startSnapshot: @escaping (PlatformMapSnapshotRequest, @escaping (Data?) -> Void) -> PlatformObservation
) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    guard let request = resource.snapshotRequest else { return .complete() }
    return Signal { subscriber in
        let pending = Atomic(value: true)
        let disposable = MetaDisposable()
        Queue.concurrentDefaultQueue().async {
            guard pending.with({ $0 }) else { return }
            let observation = startSnapshot(request) { data in
                guard pending.swap(false) else { return }
                defer { subscriber.putCompletion() }
                guard let data, !data.isEmpty else { return }
                let tempFile = TempBox.shared.tempFile(fileName: "image.jpg")
                if let _ = try? data.write(to: URL(fileURLWithPath: tempFile.path), options: .atomic) {
                    subscriber.putNext(.tempFile(tempFile))
                } else {
                    TempBox.shared.dispose(tempFile)
                }
            }
            disposable.set(ActionDisposable { observation.cancel() })
        }
        return ActionDisposable {
            _ = pending.swap(false)
            disposable.dispose()
        }
    }
}

public func fetchMapSnapshotResource(resource: MapSnapshotMediaResource) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    fetchMapSnapshotResource(resource: resource, startSnapshot: Platform.current.mapSnapshots.jpeg)
}
