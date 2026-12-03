import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import ChatModeTypes
import Localization
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import MediaDecodeXPC

final class ChatInputStagedFilesLoomHost {
    private final class Images: LoomImageSource {
        var files: [Int: ChatCustomStagedFile] = [:]
        var remove: CGImage?
        private var cache: [String: CGImage] = [:]

        func handles(_ name: String) -> Bool {
            name.hasPrefix("chatStaged:")
        }

        static func crop(_ image: CGImage, aspect size: CGSize) -> CGImage? {
            guard size.width > 0, size.height > 0, image.width > 0, image.height > 0 else { return image }
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let k = max(size.width / w, size.height / h)
            let cw = min(w, (size.width / k).rounded()), ch = min(h, (size.height / k).rounded())
            guard cw < w || ch < h else { return image }
            return image.cropping(to: CGRect(x: ((w - cw) / 2).rounded(.down), y: ((h - ch) / 2).rounded(.down), width: cw, height: ch)) ?? image
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name == "chatStaged:remove" {
                update(remove, false)
                return nil
            }
            let parts = name.split(separator: ":")
            guard parts.count >= 3, let id = Int(parts[2]), let file = files[id] else {
                update(nil, false)
                return nil
            }
            let key = name + "@\(scale)"
            if let image = cache[key] {
                update(image, false)
                return nil
            }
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

    final class Actions {
        var edit: ((Int) -> Void)?
        var remove: ((Int) -> Void)?
        var files: [Int: ChatCustomStagedFile] = [:]
        var legacyMenu: (([ContextMenuItem]) -> Void)?
        let picks = LoomContextMenuRecords.Picks()
    }

    let screen: ChatInputPartScreen
    let actions: Actions
    private let images: Images
    private var durations: [String: Double] = [:]
    private var loading: Set<String> = []
    private var files: [ChatCustomStagedFile]
    private var last: Value

    var view: NSView { screen.view }

    init?(context: any AccountContextProtocol, files: [ChatCustomStagedFile], size: NSSize) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let actions = Actions()
        let images = Images()
        let libraries = LoomLibraries([LoomTelegramLibraries.chatStaged])
        libraries.implementAction("chatStaged.edit") { [weak actions] args, _ in
            guard let id = args.first?.asInt else { return }
            actions?.edit?(id)
        }
        libraries.implementAction("chatStaged.remove") { [weak actions] args, _ in
            guard let id = args.first?.asInt else { return }
            actions?.remove?(id)
        }
        libraries.implementAction("chatStaged.pick") { [weak actions] args, _ in
            guard let id = args.first else { return }
            actions?.picks.pick(id)
        }
        libraries.implement("chatStaged.menu") { [weak actions] args in
            guard let actions, let id = args.first?.asInt, let file = actions.files[id] else { return .list([]) }
            let menu = ChatInputStagedFilesView.TileView.menu(file, edit: { [weak actions] id in actions?.edit?(id) }, remove: { [weak actions] id in actions?.remove?(id) })
            if let records = LoomContextMenuRecords.records(menu, picks: actions.picks, color: theme.colors.text) {
                return records
            }
            actions.legacyMenu?(menu.contextItems)
            return .list([])
        }
        let value = Self.record(files, previousCount: 0, durations: [:], images: images)
        actions.files = images.files
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.staged", bundle: .module), environment: environment, account: nil, frame: frame, state: ["s": value], libraries: libraries, images: images) else { return nil }
        self.screen = screen
        self.actions = actions
        self.images = images
        self.files = files
        self.last = value
        actions.legacyMenu = { [weak screen] items in
            screen?.menuView?.showMenu(items)
        }
        loadDurations(files)
    }

    private static func key(_ file: ChatCustomStagedFile) -> String {
        file.isLocal ? file.url.path : "\(file.id)"
    }

    func update(_ files: [ChatCustomStagedFile], animated: Bool) {
        let previous = self.files
        self.files = files
        let value = Self.record(files, previousCount: previous.count, durations: durations, images: images)
        actions.files = images.files
        loadDurations(files)
        guard value != last else { return }
        last = value
        if animated {
            _ = screen.handle("update", [value])
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            _ = screen.handle("update", [value])
            CATransaction.commit()
        }
    }

    private static func record(_ files: [ChatCustomStagedFile], previousCount: Int, durations: [String: Double], images: Images) -> Value {
        images.files = Dictionary(files.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        images.remove = ChatInputChipsView.symbol("xmark", color: .white, size: 9, weight: .bold)
        let textWidth = ChatInputStagedFilesView.wideTile - 12 - ChatInputStagedFilesView.icon - 10 - 26
        var thumbs = Set<String>()
        let records: [Value] = files.map { file in
            let key = Self.key(file)
            let thumb = "chatStaged:\(file.isImage ? "thumb" : "icon"):\(file.id):\(UInt(bitPattern: key.hashValue))"
            thumbs.insert(thumb)
            var fields: [String: Value] = [
                "id": .int(file.id),
                "image": .bool(file.isImage),
                "w": .double(Double(ChatInputStagedFilesView.width(file))),
                "thumb": .string(thumb),
                "name": .string(file.name),
            ]
            if !file.isImage {
                let duration = durations[key]
                let name = TextViewLayout(.initialize(string: file.name, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .middle)
                name.measure(width: textWidth)
                let infoText = ChatInputStagedFilesView.TileView.info(file, duration: duration)
                let info = TextViewLayout(.initialize(string: infoText, color: theme.colors.grayText, font: .normal(.small)), maximumNumberOfLines: 1, truncationType: .end)
                info.measure(width: textWidth + 20)
                let y = floor((ChatInputStagedFilesView.tile - (name.layoutSize.height + 2 + info.layoutSize.height)) / 2)
                fields["info"] = .string(infoText)
                fields["infoColor"] = .string(ChatInputAccessoryLoomContent.color(theme.colors.grayText))
                fields["nameY"] = .double(Double(y))
                fields["infoY"] = .double(Double(y + name.layoutSize.height + 2))
            }
            return .record(LoomRecord(fields))
        }
        images.prune(thumbs)
        let removeSize = images.remove?.systemSize ?? .zero
        let grew = files.count > previousCount
        return .record(LoomRecord([
            "files": .list(records),
            "bg": .string(ChatInputAccessoryLoomContent.color(theme.colors.grayText.withAlphaComponent(0.12))),
            "remove": .string(images.remove == nil ? "" : "chatStaged:remove"),
            "removeW": .double(Double(removeSize.width)),
            "removeH": .double(Double(removeSize.height)),
            "removeLabel": .string(L.chat.inputStagedFilesViewRemove),
            "reveal": .string(grew ? files.last.map { "tile.\($0.id)" } ?? "" : ""),
        ]))
    }

    private func loadDurations(_ files: [ChatCustomStagedFile]) {
        for file in files where !file.isImage && file.isLocal && file.duration == nil {
            let key = Self.key(file)
            if durations[key] == nil, !loading.contains(key), ChatInputStagedFilesView.TileView.isTimed(file.url) {
                loadDuration(file.url, key: key)
            }
        }
    }

    private func loadDuration(_ url: URL, key: String) {
        loading.insert(key)
        MediaDecodeClient.shared.metadata(path: url.path) { [weak self] result in
            let seconds = (try? result.get()).map { max($0.duration, $0.audioDuration) } ?? 0
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading.remove(key)
                guard seconds.isFinite, seconds > 0 else { return }
                self.durations[key] = seconds
                self.last = .null
                self.update(self.files, animated: false)
            }
        }
    }
}

final class ChatInputStagedFilesProvider {
    static var height: CGFloat { ChatInputStagedFilesView.height }

    let host: ChatInputStagedFilesLoomHost
    private let role: String
    private(set) var files: [ChatCustomStagedFile] = []

    var screen: ChatInputPartScreen { host.screen }
    var view: NSView { host.view }

    var onRemove: ((Int) -> Void)? {
        get { host.actions.remove }
        set { host.actions.remove = newValue }
    }

    var onEdit: ((Int) -> Void)? {
        get { host.actions.edit }
        set { host.actions.edit = newValue }
    }

    init?(context: any AccountContextProtocol, role: String = "staged") {
        guard let host = ChatInputStagedFilesLoomHost(context: context, files: [], size: NSMakeSize(100, ChatInputStagedFilesView.height)) else { return nil }
        self.host = host
        self.role = role
        host.view.wantsLayer = true
        host.screen.role = role
    }

    func attach(to document: ChatInputDocumentHost, animated: Bool = false) {
        guard !screen.isAttached else { return }
        screen.view.removeFromSuperview()
        screen.attach(to: document, role: role, animated: animated)
    }

    func detach(animated: Bool) {
        screen.detach(fade: animated ? 0.2 : 0)
    }

    func update(_ files: [ChatCustomStagedFile], animated: Bool) {
        self.files = files
        host.update(files, animated: animated)
    }
}
