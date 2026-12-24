import Foundation
import TelegramContext
import TelegramTheme
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram
import MediaDecodeXPC
import TelegramCore
import PlatformServices

final class ChatInputStagedFilesProvider {
    static let height = ChatInputStagedFilesView.height
    private struct File: LoomEncodableRecord {
        let id: Int, image, local: Bool, thumb, name: String
        var address: String?, coordinates: [Double]?, itemCount: Int?, duration: Double?, size: Int64?, `extension`: String?
    }

    private static let timedExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "aiff", "aif", "mp4", "mov", "m4v", "webm", "mkv", "avi"]
    private final class Images: LoomImageSource {
        var files: [Int: ChatCustomStagedFile] = [:]
        let remove = Hosts.current.symbol("xmark", color: .white, size: 9, weight: .bold)
        private var cache: [String: LoomPixelImage] = [:]

        func handles(_ name: String) -> Bool { name.hasPrefix("chatStaged:") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            if name == "chatStaged:remove" { update(remove, false); return nil }
            let parts = name.split(separator: ":")
            guard parts.count >= 3, let id = Int(parts[2]), let file = files[id] else { update(nil, false); return nil }
            let key = name + "@\(scale)"
            if let image = cache[key] { update(image, false); return nil }
            let side = file.isImage ? ChatInputStagedFilesView.tile : ChatInputStagedFilesView.icon
            var cancelled = false
            let request = ChatInputStagedFilesView.thumbnail(file, size: side, scale: scale) { [weak self] thumbnail in
                guard !cancelled else { return }
                if let thumbnail { self?.cache[key] = thumbnail }
                update(thumbnail, false)
            }
            return LoomImageRequest {
                cancelled = true
                request?.cancel()
            }
        }

        func prune(_ names: Set<String>) {
            cache = cache.filter { key, _ in names.contains(where: { key.hasPrefix($0 + "@") }) }
        }
    }

    var onEdit: ((Int) -> Void)?
    var onRemove: ((Int) -> Void)?
    let screen: ChatInputPartScreen
    private let images = Images()
    private var durations: [String: Double] = [:]
    private var loading: Set<String> = []
    private var files: [ChatCustomStagedFile] = []

    init?(context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let value = Self.record([], previousCount: 0, images: images)
        let frame = NSRect(x: 0, y: 0, width: 100, height: Self.height)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.staged", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: frame, state: ["s": value], images: images) else { return nil }
        self.screen = screen
        screen.onEvent = { [weak self] name, args in
            guard let self, let id = args.last?.asInt, let file = self.images.files[id] else { return }
            switch name {
            case "partEdit": self.onEdit?(id)
            case "partRemove": self.onRemove?(id)
            case "partFinder" where file.isLocal: Platform.current.workspace.activateFileViewerSelecting([file.url])
            default: break
            }
        }
        screen.role = "staged"
    }

    private static func key(_ file: ChatCustomStagedFile) -> String { file.isLocal ? file.url.path : "\(file.id)" }

    func update(_ files: [ChatCustomStagedFile], animated: Bool) {
        let previous = self.files.count
        self.files = files
        let value = Self.record(files, previousCount: previous, images: images) { file, key in
            if let duration = file.duration ?? self.durations[key] { return duration }
            if file.isLocal, Self.timedExtensions.contains(file.url.pathExtension.lowercased()), self.loading.insert(key).inserted {
                self.loadDuration(file.url, key: key)
            }
            return nil
        }
        if animated { screen.handle("update", [value]) }
        else { inCATransaction { screen.handle("update", [value]) } }
    }

    private static func record(_ files: [ChatCustomStagedFile], previousCount: Int, images: Images, duration: (ChatCustomStagedFile, String) -> Double? = { _, _ in nil }) -> Value {
        images.files = Dictionary(files.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var thumbs = Set<String>()
        let records = files.map { file in
            let key = Self.key(file)
            let thumb = "chatStaged:\(file.isImage ? "thumb" : "icon"):\(file.id):\(UInt(bitPattern: key.hashValue))"
            thumbs.insert(thumb)
            var facts = File(id: file.id, image: file.isImage, local: file.isLocal, thumb: thumb, name: file.name)
            if file.isImage { return facts }
            switch file.media {
            case let map as TelegramMediaMap:
                facts.address = map.venue?.address ?? ""
                facts.coordinates = [map.latitude, map.longitude]
            case let todo as TelegramMediaTodo: facts.itemCount = todo.items.count
            default:
                facts.duration = duration(file, key).flatMap { $0.isFinite ? $0 : nil }
                facts.size = file.size
                facts.extension = file.name.pathWithSingleSlashes.pathExtension
            }
            return facts
        }
        images.prune(thumbs)
        let removeSize = images.remove?.systemSize ?? .zero
        return [
            "files": records.loomValue, "previousCount": .int(previousCount),
            "remove": .string(images.remove == nil ? "" : "chatStaged:remove"),
            "removeW": loomD(removeSize.width), "removeH": loomD(removeSize.height)
        ]
    }

    private func loadDuration(_ url: URL, key: String) {
        MediaDecodeClient.shared.metadata(path: url.path) { [weak self] result in
            let seconds = (try? result.get()).map { max($0.duration, $0.audioDuration) } ?? 0
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading.remove(key)
                guard seconds.isFinite, seconds > 0 else { return }
                self.durations[key] = seconds
                self.update(self.files, animated: false)
            }
        }
    }
}
