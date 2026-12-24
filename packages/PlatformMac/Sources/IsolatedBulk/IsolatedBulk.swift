import BoundedMemory
import Foundation
import IOSurface
import PlatformServices

public final class XPCFrameSurface: IsolatedFrameSurface {
    private let surface: IOSurface

    public init?(byteCount: Int, rowBytes: Int) {
        guard byteCount > 0, (1 ... Int(Int32.max)).contains(rowBytes) else { return nil }
        let aligned = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, max(16, rowBytes))
        guard aligned >= rowBytes else { return nil }
        let rows = (byteCount - 1) / aligned + 1
        guard rows <= Int.max / aligned,
              let surface = IOSurface(properties: [.width: aligned / 4, .height: rows, .bytesPerElement: 4, .bytesPerRow: aligned, .pixelFormat: 0x42475241]),
              surface.allocationSize >= byteCount else { return nil }
        self.surface = surface
    }

    public var allocationSize: Int { surface.allocationSize }
    public var attachment: AnyObject { surface }

    public static func writeFrames(to attachment: AnyObject, byteCount: Int, maximumBytes: Int, width: Int32, height: Int32, bytesPerRow: Int32,
                                   render: @escaping (Int32, UnsafeMutablePointer<UInt8>, Int32, Int32, Int32) -> Bool,
                                   draw: (_ write: (Int32, Int) -> Bool) -> Bool) -> Bool {
        guard width > 0, height > 0, Int(bytesPerRow) >= Int(width) * 4, bytesPerRow % 4 == 0 else { return false }
        let frameBytes = Int(height) * Int(bytesPerRow)
        guard frameBytes <= byteCount else { return false }
        return withWritableAttachment(attachment, minimumBytes: byteCount, maximumBytes: maximumBytes) { surface in
            guard IOSurfaceGetPlaneCount(surface) == 0 else { return false }
            let base = IOSurfaceGetBaseAddress(surface)
            return draw { index, offset in
                guard offset >= 0, offset <= byteCount - frameBytes, offset % 4 == 0 else { return false }
                return base.advanced(by: offset).withMemoryRebound(to: UInt8.self, capacity: frameBytes) {
                    render(index, $0, width, height, bytesPerRow)
                }
            }
        }
    }

    public static func withWritableAttachment(_ attachment: AnyObject, minimumBytes: Int, maximumBytes: Int, draw: (IOSurfaceRef) -> Bool) -> Bool {
        guard let surface = attachment as? IOSurface, surface.allocationSize >= minimumBytes, surface.allocationSize <= maximumBytes,
              surface.lock(options: [], seed: nil) == kIOReturnSuccess else { return false }
        defer { surface.unlock(options: [], seed: nil) }
        return draw(surface as IOSurfaceRef)
    }

    public static func warmUpWrites() {
        if let surface = IOSurface(properties: [.width: 16, .height: 1, .bytesPerElement: 4]) {
            _ = withWritableAttachment(surface, minimumBytes: 0, maximumBytes: Int.max) { _ in true }
        }
    }

    public func copy(offset: Int, count: Int, into pixels: inout [UInt8]) -> Bool {
        guard surface.planeCount == 0, count > 0, count <= pixels.count,
              SurfaceBytes.contains(surface, offset: offset, count: count),
              surface.lock(options: .readOnly, seed: nil) == kIOReturnSuccess else { return false }
        defer { surface.unlock(options: .readOnly, seed: nil) }
        guard let bytes = BMSurfaceCreateBytesNoCopy(surface as IOSurfaceRef, offset, count, false) as NSData?, bytes.length == count else { return false }
        bytes.getBytes(&pixels, length: count)
        return true
    }
}

public extension IsolatedAttachments {
    init(files: [FileHandle] = [], ioSurfaces: [IOSurface]) { self.init(files: files, surfaces: ioSurfaces) }

    var ioSurfaces: [IOSurface] { surfaces.compactMap { $0 as? IOSurface } }
}

public extension IsolatedMessage {
    static let maximumInlineBytes = 1 << 17
    private static let surfaceRowBytes = 16384

    init?(bulk bytes: Data) {
        guard bytes.count > Self.maximumInlineBytes else {
            self.init(bytes)
            return
        }
        guard let count = UInt32(exactly: bytes.count), let surface = Self.surface(holding: bytes) else { return nil }
        var header = IsolatedWriter(capacity: 4)
        header.put(count)
        self.init(header.data, attachments: IsolatedAttachments(ioSurfaces: [surface]))
    }

    init(head: Data, bulk: Data, surface extra: IOSurface? = nil) {
        let surface = bulk.count > Self.maximumInlineBytes && bulk.count <= Int(UInt32.max) ? Self.surface(holding: bulk) : nil
        var writer = IsolatedWriter(capacity: head.count + 9 + (surface == nil ? bulk.count : 0))
        writer.put(head)
        writer.put(surface == nil)
        if surface == nil { writer.put(bulk) } else { writer.put(UInt32(bulk.count)) }
        self.init(writer.data, attachments: IsolatedAttachments(ioSurfaces: [surface, extra].compactMap { $0 }))
    }

    private static func surface(holding bytes: Data) -> IOSurface? {
        let rows = (bytes.count - 1) / surfaceRowBytes + 1
        guard let surface = IOSurface(properties: [.width: surfaceRowBytes / 4, .height: rows, .bytesPerElement: 4,
                                                   .bytesPerRow: surfaceRowBytes, .pixelFormat: 0x42475241]),
              SurfaceBytes.write(bytes, to: surface, at: 0) else { return nil }
        return surface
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

public struct IsolatedBulkMessage {
    public let head: Data
    public let count: Int
    public let surface: IOSurface?
    private let source: Source

    private enum Source {
        case inline(Data), surface(IOSurface)
    }

    public init?(_ message: IsolatedMessage) {
        let surfaces = message.attachments.ioSurfaces
        guard message.attachments.files.isEmpty, surfaces.count == message.attachments.surfaces.count, surfaces.count <= 2,
              let parts = IsolatedReader.read(message.data, { reader -> (Data, Data?, Int) in
                  let head = try reader.slice(maximum: message.data.count)
                  guard try reader.bool() else { return (head, nil, Int(try reader.integer(UInt32.self))) }
                  let bytes = try reader.slice(maximum: message.data.count)
                  return (head, bytes, bytes.count)
              }) else { return nil }
        head = parts.0
        count = parts.2
        if let bytes = parts.1 {
            guard surfaces.count <= 1 else { return nil }
            source = .inline(bytes)
            surface = surfaces.first
        } else {
            guard let carrier = surfaces.first, count > IsolatedMessage.maximumInlineBytes, SurfaceBytes.contains(carrier, offset: 0, count: count) else { return nil }
            source = .surface(carrier)
            surface = surfaces.count == 2 ? surfaces[1] : nil
        }
    }

    public var carrier: IOSurface? {
        guard case let .surface(surface) = source else { return nil }
        return surface
    }

    public func copyBytes() -> Data? {
        switch source {
        case let .inline(bytes): return bytes.subdata(in: bytes.startIndex ..< bytes.endIndex)
        case let .surface(surface): return SurfaceBytes.copy(surface, offset: 0, count: count)
        }
    }
}

public extension SurfaceBytes {
    static func alignedRow(_ bytes: Int) -> Int {
        IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, bytes)
    }

    static func removeAllValues(_ surface: Buffer) {
        IOSurfaceRemoveAllValues(surface)
    }

    static func readOnlyBytes(_ surface: Buffer, count: Int) -> Data? {
        BMSurfaceCreateReadOnlyBytes(surface, count) as Data?
    }

    static func metrics(of surface: Buffer) -> (width: Int, height: Int, pixelFormat: UInt32, bytesPerElement: Int, planeCount: Int, bytesPerRow: Int, allocationSize: Int) {
        (surface.width, surface.height, surface.pixelFormat, surface.bytesPerElement, surface.planeCount, surface.bytesPerRow, surface.allocationSize)
    }
}
