import PlatformServices

package final class MapSnapshotTiles: DesktopMapTileTransport {
    private let cancelled = Locked(Set<DesktopMapTile>())
    package var cancellationCount: Int { cancelled.value.count }
    package private(set) var replies: [DesktopMapTile: ([UInt8]?) -> Void] = [:]
    package var synchronousImage: ((DesktopMapTile) -> [UInt8])?

    package init(synchronousImage: ((DesktopMapTile) -> [UInt8])? = nil) { self.synchronousImage = synchronousImage }

    package func load256RGBA(_ tile: DesktopMapTile, completion: @escaping ([UInt8]?) -> Void) -> PlatformObservation {
        replies[tile] = completion
        if let synchronousImage { completion(synchronousImage(tile)) }
        return PlatformBlockObservation { [cancelled] in
            cancelled.change { $0.insert(tile) }
            completion(nil)
        }
    }

    package func snapshotsRejectingEncoding(_ fail: @escaping () -> Void) -> DesktopMapSnapshots {
        DesktopMapSnapshots(transport: self, encodeJPEG: { _, _, _, _ in fail(); return nil }, deliver: { $0() })
    }
}
