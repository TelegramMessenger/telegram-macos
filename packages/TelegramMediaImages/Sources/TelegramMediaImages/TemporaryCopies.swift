import Foundation
import FoundationUtils
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources

public final class TemporaryCopies {
    public static let queue = DispatchQueue(label: "TelegramMediaImages.TemporaryCopies", qos: .utility)
    private let state = Atomic<(files: Set<String>, kept: Set<String>?)>(value: ([], nil))

    public init() {}

    public func add(_ files: Set<String>) {
        if let kept = state.modify({ ($0.files.union(files), $0.kept) }).kept {
            remove(files.subtracting(kept))
        }
    }

    public func add(_ media: EngineMedia) {
        add(Set([media].compactMap(file)))
    }

    public func close(keeping sent: [EngineMedia]) {
        let paths = sent.compactMap(file), kept = Set(paths + paths.compactMap { PendingVideoRenders.shared.info(for: $0)?.source })
        remove(state.modify { ($0.files, kept) }.files.subtracting(kept))
    }

    private func remove(_ files: Set<String>) {
        prepareQueue.async {
            Self.queue.async { files.forEach(PlatformFiles.removeTemporary) }
        }
    }

    private func file(_ media: EngineMedia) -> String? {
        let resource: TelegramMediaResource? = switch media {
        case let .image(image): image.representations.last?.resource
        case let .file(file): file.resource
        default: nil
        }
        return (resource as? LocalFileReferenceMediaResource)?.localFilePath ?? (resource as? LocalPathMediaResource)?.path
    }
}
