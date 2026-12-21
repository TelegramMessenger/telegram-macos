import QuartzCore
import TelegramContext
import TelegramTheme
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import MediaDecodeXPC
import TelegramCore
import PlatformServices

final class ChatInputStagedFilesProvider {
    static let height = ChatInputStagedFilesView.height
    private static let timedExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "aiff", "aif", "mp4", "mov", "m4v", "webm", "mkv", "avi"]
    private final class Images: LoomImageSource {
        var files: [Int: ChatCustomStagedFile] = [:]
        let remove = ChatInputChipsView.symbol("xmark", color: .white, size: 9, weight: .bold)
        private var cache: [String: CGImage] = [:]

        func handles(_ name: String) -> Bool { name.hasPrefix("chatStaged:") }

        static func crop(_ image: CGImage, aspect size: CGSize) -> CGImage? {
            guard size.width > 0, size.height > 0, image.width > 0, image.height > 0 else { return image }
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let k = max(size.width / w, size.height / h)
            let cw = min(w, (size.width / k).rounded()), ch = min(h, (size.height / k).rounded())
            guard cw < w || ch < h else { return image }
            return image.cropping(to: CGRect(x: ((w - cw) / 2).rounded(.down), y: ((h - ch) / 2).rounded(.down), width: cw, height: ch)) ?? image
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name == "chatStaged:remove" { update(remove, false); return nil }
            let parts = name.split(separator: ":")
            guard parts.count >= 3, let id = Int(parts[2]), let file = files[id] else { update(nil, false); return nil }
            let key = name + "@\(scale)"
            if let image = cache[key] { update(image, false); return nil }
            let side = file.isImage ? ChatInputStagedFilesView.tile : ChatInputStagedFilesView.icon
            let fill = name.hasPrefix("chatStaged:thumb:")
            var cancelled = false
            let request = ChatInputStagedFilesView.thumbnail(file, size: side, scale: scale) { [weak self] thumbnail in
                guard !cancelled else { return }
                let image = fill ? thumbnail.flatMap { Images.crop($0, aspect: size) } : thumbnail
                if let image { self?.cache[key] = image }
                update(image, false)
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
        let records: [Value] = files.map { file in
            let key = Self.key(file)
            let thumb = "chatStaged:\(file.isImage ? "thumb" : "icon"):\(file.id):\(UInt(bitPattern: key.hashValue))"
            thumbs.insert(thumb)
            var fields: LoomRecord = ["id": .int(file.id), "image": .bool(file.isImage), "local": .bool(file.isLocal),
                                      "thumb": .string(thumb), "name": .string(file.name)]
            if file.isImage { return .record(fields) }
            switch file.media {
            case let map as TelegramMediaMap:
                fields["address"] = .string(map.venue?.address ?? "")
                fields["coordinates"] = .list([.double(map.latitude), .double(map.longitude)])
            case let todo as TelegramMediaTodo: fields["itemCount"] = .int(todo.items.count)
            default:
                if let seconds = duration(file, key), seconds.isFinite { fields["duration"] = .double(seconds) }
                if file.size > 0 { fields["sizeText"] = .string(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)) }
                fields["extension"] = .string((file.name as NSString).pathExtension)
            }
            return .record(fields)
        }
        images.prune(thumbs)
        let removeSize = images.remove?.systemSize ?? .zero
        return [
            "files": .list(records), "previousCount": .int(previousCount),
            "bg": .string(ChatInputAccessoryLoomContent.color(theme.colors.grayText.withAlphaComponent(0.12))),
            "infoColor": .string(ChatInputAccessoryLoomContent.color(theme.colors.grayText)),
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
