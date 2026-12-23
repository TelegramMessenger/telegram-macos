import BoundedMemory
import Foundation
import IOSurface
import PlatformServices

public extension IsolatedMessage {
    static let maximumInlineBytes = 1 << 20
    private static let surfaceRowBytes = 16384

    init?(bulk bytes: Data) {
        guard bytes.count > Self.maximumInlineBytes else {
            self.init(bytes)
            return
        }
        let rows = (bytes.count - 1) / Self.surfaceRowBytes + 1
        guard let count = UInt32(exactly: bytes.count),
              let surface = IOSurface(properties: [.width: Self.surfaceRowBytes / 4, .height: rows, .bytesPerElement: 4,
                                                   .bytesPerRow: Self.surfaceRowBytes, .pixelFormat: 0x42475241]),
              SurfaceBytes.write(bytes, to: surface, at: 0) else { return nil }
        var header = IsolatedWriter(capacity: 4)
        header.put(count)
        self.init(header.data, attachments: IsolatedAttachments(ioSurfaces: [surface]))
    }

    var bulkCount: Int? {
        guard !attachments.isEmpty else { return data.count <= Self.maximumInlineBytes ? data.count : nil }
        guard attachments.files.isEmpty, attachments.surfaces.count == 1, let surface = attachments.ioSurfaces.first,
              let count = IsolatedReader.read(data, { Int(try $0.integer(UInt32.self)) }), count > Self.maximumInlineBytes,
              SurfaceBytes.contains(surface, offset: 0, count: count) else { return nil }
        return count
    }

    func copyBulk() -> Data? {
        guard let count = bulkCount else { return nil }
        return attachments.ioSurfaces.first.map { SurfaceBytes.copy($0, offset: 0, count: count) } ?? data
    }
}
