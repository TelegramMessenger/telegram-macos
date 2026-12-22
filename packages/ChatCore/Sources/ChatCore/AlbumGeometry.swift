import AlbumGeometry
import PlatformServices

public typealias ChatAlbumGrid = AlbumGeometry.ChatAlbumGrid

public extension ChatAlbumGrid.Cell {
    var positionFlags: PlatformCorners {
        get { PlatformCorners(rawValue: corners.rawValue) }
        set { corners = .init(rawValue: newValue.rawValue) }
    }
}
