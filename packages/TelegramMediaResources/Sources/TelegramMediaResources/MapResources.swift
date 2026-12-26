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

public struct MapSnapshotServerPoint: Equatable {
    public let accessHash: Int64
    public let accuracyRadius: Int32?
    public init(accessHash: Int64, accuracyRadius: Int32?) {
        self.accessHash = accessHash
        self.accuracyRadius = accuracyRadius
    }
}

public class MapSnapshotMediaResource: TelegramMediaResource {
    public let latitude: Double
    public let longitude: Double
    public let width: Int32
    public let height: Int32
    public let zoom: Int32
    public let serverPoint: MapSnapshotServerPoint?
    public init(latitude: Double, longitude: Double, width: Int32, height: Int32, zoom: Int32, serverPoint: MapSnapshotServerPoint? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.width = width
        self.height = height
        self.zoom = zoom
        self.serverPoint = serverPoint
    }

    public convenience init(map: TelegramMediaMap, width: Int32, height: Int32, zoom: Int32) {
        self.init(latitude: map.latitude, longitude: map.longitude, width: width, height: height, zoom: zoom, serverPoint: MapPictureHooks.current?.serverPoint(map))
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
        self.serverPoint = decoder.decodeOptionalInt64ForKey("ah").map { MapSnapshotServerPoint(accessHash: $0, accuracyRadius: decoder.decodeOptionalInt32ForKey("ar")) }
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeDouble(self.latitude, forKey: "lt")
        encoder.encodeDouble(self.longitude, forKey: "ln")
        encoder.encodeInt32(self.width, forKey: "w")
        encoder.encodeInt32(self.height, forKey: "h")
        encoder.encodeInt32(self.zoom, forKey: "z")
        if let serverPoint {
            encoder.encodeInt64(serverPoint.accessHash, forKey: "ah")
            if let radius = serverPoint.accuracyRadius {
                encoder.encodeInt32(radius, forKey: "ar")
            }
        }
    }
    
    public var id: MediaResourceId {
        return .init(MapSnapshotMediaResourceId(latitude: self.latitude, longitude: self.longitude, width: self.width, height: self.height, zoom: self.zoom).uniqueId)
    }
    
    public func isEqual(to: MediaResource) -> Bool {
        if let to = to as? MapSnapshotMediaResource {
            return self.latitude == to.latitude && self.longitude == to.longitude && self.width == to.width && self.height == to.height && self.zoom == to.zoom && self.serverPoint == to.serverPoint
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

public struct MapServerPictureSize: Equatable {
    public let width: Int32
    public let height: Int32
    public let zoom: Int32
    public let scale: Int32
}

extension MapSnapshotMediaResource {
    public var serverPictureSize: MapServerPictureSize? {
        guard width > 0, height > 0 else { return nil }
        let scale = max(width, height) <= 2048 ? 2 : 3
        var pointsWide = (Int(width) + scale - 1) / scale, pointsHigh = (Int(height) + scale - 1) / scale
        let fit = min(1, 1024 / Double(max(pointsWide, pointsHigh)))
        pointsWide = min(1024, max(16, Int((Double(pointsWide) * fit).rounded())))
        pointsHigh = min(1024, max(16, Int((Double(pointsHigh) * fit).rounded())))
        return MapServerPictureSize(width: Int32(pointsWide), height: Int32(pointsHigh), zoom: min(20, max(13, zoom)), scale: Int32(scale))
    }
}

public struct MapPictureHooks {
    public let serverPoint: (TelegramMediaMap) -> MapSnapshotServerPoint?
    public let serverPicture: (Account, MapSnapshotMediaResource, MapSnapshotServerPoint) -> Signal<Data?, NoError>

    public init(serverPoint: @escaping (TelegramMediaMap) -> MapSnapshotServerPoint?,
                serverPicture: @escaping (Account, MapSnapshotMediaResource, MapSnapshotServerPoint) -> Signal<Data?, NoError>) {
        self.serverPoint = serverPoint
        self.serverPicture = serverPicture
    }

    private static let lock = NSLock()
    private static var installed: MapPictureHooks?

    public static var current: MapPictureHooks? {
        lock.lock()
        defer { lock.unlock() }
        return installed
    }

    public static func install(_ hooks: MapPictureHooks?) {
        lock.lock()
        installed = hooks
        lock.unlock()
    }
}

private func mapSnapshotFile(_ data: Data) -> CachedMediaResourceRepresentationResult? {
    let tempFile = TempBox.shared.tempFile(fileName: "image.jpg")
    if let _ = try? data.write(to: URL(fileURLWithPath: tempFile.path), options: .atomic) {
        return .tempFile(tempFile)
    }
    TempBox.shared.dispose(tempFile)
    return nil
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
                guard let data, !data.isEmpty, let file = mapSnapshotFile(data) else { return }
                subscriber.putNext(file)
            }
            disposable.set(ActionDisposable { observation.cancel() })
        }
        return ActionDisposable {
            _ = pending.swap(false)
            disposable.dispose()
        }
    }
}

func fetchMapSnapshotResource(
    resource: MapSnapshotMediaResource,
    serverPicture: ((MapSnapshotMediaResource, MapSnapshotServerPoint) -> Signal<Data?, NoError>)?,
    startSnapshot: @escaping (PlatformMapSnapshotRequest, @escaping (Data?) -> Void) -> PlatformObservation
) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    guard let serverPicture, let point = resource.serverPoint, resource.serverPictureSize != nil else {
        return fetchMapSnapshotResource(resource: resource, startSnapshot: startSnapshot)
    }
    return serverPicture(resource, point)
    |> take(1)
    |> mapToSignal { data -> Signal<CachedMediaResourceRepresentationResult, NoError> in
        if let data, !data.isEmpty, let file = mapSnapshotFile(data) {
            return .single(file)
        }
        return fetchMapSnapshotResource(resource: resource, startSnapshot: startSnapshot)
    }
}

public func fetchMapSnapshotResource(resource: MapSnapshotMediaResource) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    fetchMapSnapshotResource(resource: resource, startSnapshot: Platform.current.mapSnapshots.jpeg)
}

public func fetchMapSnapshotResource(account: Account, resource: MapSnapshotMediaResource) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    let hooks = MapPictureHooks.current
    return fetchMapSnapshotResource(resource: resource, serverPicture: hooks.map { hooks in { hooks.serverPicture(account, $0, $1) } }, startSnapshot: Platform.current.mapSnapshots.jpeg)
}
