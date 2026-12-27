import Foundation
import PlatformServices

public final class StandInPasteboard: MemoryPasteboard {
    public private(set) var pictures: [PlatformImage] = []
    override public var canReadImage: Bool { !pictures.isEmpty }

    override public func write(fileURLs: [URL], images: [PlatformImage]) -> Bool {
        pictures = images
        return super.write(fileURLs: fileURLs, images: images) || !images.isEmpty
    }

    override public func copyImage(_ image: PlatformImage) -> Bool { write(fileURLs: [], images: [image]) }
}
