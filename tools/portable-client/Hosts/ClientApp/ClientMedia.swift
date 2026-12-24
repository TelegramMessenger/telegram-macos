import CLoomHost
import ClientDownloads
import ClientUploads
import Foundation
import LoomCore
import MediaPlayback
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientItem {
    enum Kind { case photo, video, animation, sticker, round, voice, music, file }

    let kind: Kind
    let key: String
    var size: CGSize
    var message: MessageId?
    var still: ClientResource?
    var motion: ClientResource?
    var original: ClientResource?
    var fileName = ""
    var isGuarded = false
    var isSingleColor = false
    var bytes: Int64 = 0
    var tiny: Data?
    var duration = 0.0
    var title = ""
    var performer = ""
    var waveform: Data?
    var row = ""
    var isConsumed = true
    var isUploading = false

    var name: String {
        let name = ClientMedia.prefix + key
        guard kind == .video, let message else { return name }
        return "\(name):\(message.peerId.toInt64()):\(message.namespace):\(message.id)"
    }

    var isFloating: Bool { kind == .sticker || kind == .round }
    var isAudio: Bool { kind == .voice || kind == .music }
    var isCard: Bool { isAudio || kind == .file }
    var isLooping: Bool { kind == .animation || kind == .sticker || kind == .round }

    func inlineTint(_ ink: Ink?) -> Ink? { isSingleColor ? ink : nil }

    func stillFrame(_ image: ClientImage?, thumbnail: @autoclosure () -> ClientImage?, tint: Ink?) -> (image: ClientImage, tint: Ink?)? {
        if let image { return (image, still?.type == .sticker ? tint : nil) }
        return thumbnail().map { ($0, nil) }
    }

    mutating func shrink(to width: CGFloat) {
        guard size.width > width else { return }
        size = CGSize(width: width, height: max(40, (size.height * width / size.width).rounded()))
    }

    static func peaks(_ data: Data?) -> [Int] {
        let bytes = [UInt8](data ?? Data())
        return (0 ..< bytes.count * 8 / 5).map { index in
            let bit = index * 5, low = Int(bytes[bit / 8]), high = bit / 8 + 1 < bytes.count ? Int(bytes[bit / 8 + 1]) : 0
            return (low | high << 8) >> (bit % 8) & 31
        }
    }
}

struct ClientSound: Equatable {
    var message: MessageId?
    var isPlaying = false
}

final class ClientMedia {
    static let prefix = "client-media:"
    static let emoji = "client-emoji:"
    static let button = "client-button:"
    private static let reaction = "chat-reaction-emoji:"
    private static let loopLimit: Int64 = 20 << 20

    let pictures: ClientPictures
    let downloads: Downloads
    let uploads: Uploads
    private(set) var player: ClientPlayer?
    var protected: Set<PeerId> = []
    var changed: (() -> Void)?
    var advanced: (() -> Void)?
    private let sounds = ValuePromise(ClientSound(), ignoreRepeated: true)
    private let account: Account
    private let engine: TelegramEngine
    private let films = ClientFilms()
    private let disposables = DisposableSet()
    private var items: [String: ClientItem] = [:]
    private var customs: [Int64: ClientItem] = [:]
    private var wanted = Set<Int64>()
    private var asked = Set<Int64>()
    private var animated: [String: TelegramMediaFile]?
    private var isReading = false

    init(_ account: Account, engine: TelegramEngine, pictures: ClientPictures) {
        (self.account, self.engine, self.pictures, downloads, uploads) = (account, engine, pictures, Downloads(account.postbox.mediaBox), Uploads(account.pendingMessageManager.pendingMediaUploads))
        let moved: (Bool) -> Void = { [weak self] settled in
            settled ? self?.changed?() : self?.advanced?()
            loom_host_redraw()
        }
        (uploads.changed, downloads.changed) = (moved, moved)
    }

    deinit { disposables.dispose() }

    func item(_ message: Message) -> ClientItem? {
        guard let item = describe(message) else { return nil }
        items[item.key] = item
        return item
    }

    func describe(_ message: Message) -> ClientItem? {
        guard var item = message.media.lazy.compactMap({ self.item($0, message) }).first ?? lone(message) else { return nil }
        (item.message, item.row) = (message.id, String(message.stableId))
        item.isUploading = item.original?.resource is LocalFileMediaResource && message.flags.contains(.Unsent) && !message.flags.contains(.Failed)
        item.isGuarded = isProtected(message) || message.containsSecretMedia
        item.isConsumed = message.attributes.lazy.compactMap { $0 as? ConsumableContentMessageAttribute }.first?.consumed ?? true
        return item
    }

    func isProtected(_ message: Message) -> Bool {
        protected.contains(message.id.peerId) || Self.restricted(message)
    }

    static func restricted(_ message: Message) -> Bool {
        message.isCopyProtected() || message.attributes.contains { ($0 as? EphemeralMessageAttribute)?.isForwardingDisabled == true }
    }

    func source(_ item: ClientItem) -> DownloadSource? {
        item.isGuarded ? nil : item.original.map { DownloadSource($0.resource, name: item.fileName, message: item.message, fetch: $0.fetch(account.postbox.mediaBox)) }
    }

    func photo(_ item: ClientItem) -> String? {
        guard item.kind == .photo, !item.isGuarded else { return nil }
        return [item.original, item.still].lazy.compactMap { $0.flatMap { self.account.postbox.mediaBox.completedResourcePath($0.resource) } }.first
    }

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return formatter
    }()

    private static func unnamed(_ prefix: String, _ mimeType: String, _ message: Message?) -> String {
        let kind = String(mimeType.split(separator: "/").last ?? ""), plain = kind.count < 5 && kind.allSatisfy { $0.isLetter || $0.isNumber } ? kind : ""
        let ending = ["audio/mpeg": "mp3", "image/jpeg": "jpg", "video/quicktime": "mov", "text/plain": "txt"][mimeType] ?? plain
        return prefix + "_" + stamp.string(from: message.map { Date(timeIntervalSince1970: Double($0.timestamp)) } ?? Date()) + (ending.isEmpty ? "" : "." + ending)
    }

    private static func area(_ size: PixelDimensions) -> Int64 { Int64(size.width) * Int64(size.height) }

    private static func fitted(_ size: PixelDimensions, _ side: Double) -> CGSize {
        let width = Double(max(1, size.width)), height = Double(max(1, size.height)), scale = min(side / width, side / height)
        return CGSize(width: max(40, (width * scale).rounded()), height: max(40, (height * scale).rounded()))
    }

    private func item(_ media: Media, _ message: Message) -> ClientItem? {
        func source(_ resource: TelegramMediaResource, _ type: MediaResourceUserContentType) -> ClientResource {
            ClientResource(resource: resource, reference: .media(media: .message(message: MessageReference(message), media: media), resource: resource), type: type, peerId: message.id.peerId)
        }
        if let image = media as? TelegramMediaImage {
            let sizes = image.representations.sorted { Self.area($0.dimensions) < Self.area($1.dimensions) }
            guard let chosen = sizes.last(where: { max($0.dimensions.width, $0.dimensions.height) <= 1280 }) ?? sizes.first else { return nil }
            return ClientItem(kind: .photo, key: "photo \(image.imageId.namespace) \(image.imageId.id)", size: Self.fitted(chosen.dimensions, 300), still: source(chosen.resource, .image), original: source((sizes.last ?? chosen).resource, .image),
                              fileName: Self.unnamed("photo", "image/jpeg", message), tiny: image.immediateThumbnailData)
        }
        return (media as? TelegramMediaFile).map { item($0, message, source) }
    }

    private func item(_ file: TelegramMediaFile, _ message: Message? = nil, side: Double? = nil, _ source: (TelegramMediaResource, MediaResourceUserContentType) -> ClientResource) -> ClientItem {
        let preview = file.previewRepresentations.max { Self.area($0.dimensions) < Self.area($1.dimensions) }, isTGS = file.isAnimatedSticker
        let isSticker = file.isSticker || file.isCustomEmoji || isTGS || file.isVideoSticker, isPicture = isSticker && !file.isVideoSticker
        let kind: ClientItem.Kind
        if isSticker { kind = .sticker } else if file.isVoice { kind = .voice } else if file.isInstantVideo { kind = .round } else if file.isAnimated { kind = .animation } else if file.isVideo { kind = .video } else if file.isMusic { kind = .music } else { kind = .file }
        let size = file.dimensions ?? preview?.dimensions ?? PixelDimensions(width: 512, height: 512)
        let limit = side ?? (kind == .sticker ? 160 : kind == .round ? 200 : 300)
        var item = ClientItem(kind: kind, key: "file \(file.fileId.namespace) \(file.fileId.id)", size: kind == .round ? CGSize(width: limit, height: limit) : Self.fitted(size, limit), tiny: file.immediateThumbnailData)
        item.still = isPicture ? source(file.resource, .sticker) : preview.map { source($0.resource, .image) }
        item.bytes = file.size ?? 0
        item.original = source(file.resource, isSticker ? .sticker : item.isAudio ? .audio : kind == .file ? .file : .video)
        if kind != .file, !isPicture || isTGS { item.motion = item.original }
        item.fileName = file.fileName ?? Self.unnamed(item.isAudio ? "audio" : kind == .file ? "file" : "video", file.mimeType, message)
        for attribute in file.attributes {
            switch attribute {
            case let .CustomEmoji(_, isSingleColor, _, _): item.isSingleColor = isSingleColor
            case let .Video(duration, _, _, _, _, _, _): item.duration = min(max(0, duration), 604_800)
            case let .Audio(_, duration, title, performer, waveform): (item.duration, item.title, item.performer, item.waveform) = (Double(duration), title ?? file.fileName ?? "", performer ?? "", waveform)
            default: break
            }
        }
        if item.isCard { item.size = CGSize(width: kind == .music ? 230 : min(230, max(130, 110 + item.duration * 4)), height: 40) }
        return item
    }

    private func lone(_ message: Message) -> ClientItem? {
        guard message.media.isEmpty, message.text.utf16.count <= 16 else { return nil }
        for entity in message.textEntitiesAttribute?.entities ?? [] {
            guard case let .CustomEmoji(_, id) = entity.type, entity.range == 0 ..< message.text.utf16.count else { return nil }
            return custom(id, message).map { ClientItem(kind: .sticker, key: $0.key, size: CGSize(width: 112, height: 112), still: $0.still, motion: $0.motion, bytes: $0.bytes, tiny: $0.tiny) }
        }
        guard message.text.count == 1, let first = message.text.unicodeScalars.first?.properties, first.isEmojiPresentation || (first.isEmoji && message.text.unicodeScalars.contains("\u{fe0f}")) else { return nil }
        guard let animated else {
            readAnimated()
            return nil
        }
        return animated[Self.plain(message.text)].map { item($0, side: 112) { self.standalone($0, $1) } }
    }

    private static func plain(_ emoji: String) -> String { String(String.UnicodeScalarView(emoji.unicodeScalars.filter { $0 != "\u{fe0f}" })) }

    static func stickerName(_ file: TelegramMediaFile) -> String {
        Self.prefix + "sticker-\(file.fileId.namespace)-\(file.fileId.id)"
    }

    @discardableResult
    func sticker(_ file: TelegramMediaFile) -> String {
        let key = "sticker-\(file.fileId.namespace)-\(file.fileId.id)"
        if items[key] == nil { items[key] = item(file, side: 70) { standalone($0, $1) } }
        return Self.prefix + key
    }

    func picture(_ file: URL) -> ClientImage? { pictures.image(file, edge: 300 * Screen.scale) }

    private func standalone(_ resource: TelegramMediaResource, _ type: MediaResourceUserContentType) -> ClientResource {
        ClientResource(resource: resource, reference: .standalone(resource: resource), type: type, peerId: nil)
    }

    private func readAnimated() {
        guard !isReading else { return }
        isReading = true
        disposables.add((engine.stickers.loadedStickerPack(reference: .animatedEmoji, forceActualized: false) |> deliverOnMainQueue).start(next: { [weak self] pack in
            guard let self, case let .result(_, items, _) = pack else { return }
            var found: [String: TelegramMediaFile] = [:]
            for item in items {
                for emoji in item.getStringRepresentationsOfIndexKeys() { found[Self.plain(emoji)] = item.file._parse() }
            }
            self.animated = found
            self.changed?()
        }))
    }

    @discardableResult
    func custom(_ id: Int64, _ message: Message?) -> ClientItem? {
        if let known = customs[id] { return known }
        if let file = message?.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: id)] as? TelegramMediaFile {
            learn(id, file)
        } else if asked.insert(id).inserted {
            if wanted.isEmpty { DispatchQueue.main.async { [weak self] in self?.resolve() } }
            wanted.insert(id)
        }
        return customs[id]
    }

    func know(_ file: TelegramMediaFile, thumbnailOf pack: StickerPackReference? = nil) {
        guard customs[file.fileId.id] == nil else { return }
        var owned = stickerPackFileReference(file)
        for case let .CustomEmoji(_, _, _, reference?) in file.attributes { owned = .stickerPack(stickerPack: reference, media: file) }
        customs[file.fileId.id] = item(file) { resource, type in
            ClientResource(resource: resource, reference: pack.map { .stickerPackThumbnail(stickerPack: $0, resource: resource) } ?? owned.resourceReference(resource), type: type, peerId: nil)
        }
    }

    private func learn(_ id: Int64, _ file: TelegramMediaFile) { customs[id] = item(file) { standalone($0, $1) } }

    private func resolve() {
        disposables.add((engine.stickers.resolveInlineStickers(fileIds: Array(wanted)) |> deliverOnMainQueue).start(next: { [weak self] files in
            for (id, file) in files { self?.learn(id, file) }
            self?.changed?()
            loom_host_redraw()
        }))
        wanted = []
    }

    func custom(_ name: String, _ canvas: Canvas, _ rect: CGRect, on screen: Screen?) -> Bool {
        guard let id = Int64(name.hasSuffix(":still") ? String(name.dropLast(6)) : name) else { return false }
        custom(id, nil)
        return draw(Self.emoji + String(id), canvas, rect, on: screen)
    }

    static func emojiFallback(_ name: String, draw: (Int64) -> Bool) -> String? {
        let parts = name.dropFirst(emoji.count).split(separator: ":", maxSplits: 1)
        guard let first = parts.first, let id = Int64(first), !draw(id), parts.count == 2 else { return nil }
        return String(parts[1])
    }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect, on screen: Screen?, inlineInk: Ink? = nil) -> Bool {
        if name.hasPrefix(Self.emoji) {
            let fallback = Self.emojiFallback(name) { id in
                guard let item = customs[id] else { return false }
                return draw(item, canvas, rect, tint: item.inlineTint(inlineInk))
            }
            if let fallback, let screen {
                let font = FontSpec(size: rect.width / 1.25, weight: "regular")
                let line = screen.type.line(fallback, screen.face(font), screen.ink("text"))
                canvas.clipping(rect, Radii()) {
                    $0.text(line, x: Double(rect.minX), y: Double(rect.midY - line.size.height / 2), width: Double(rect.width), align: .center)
                }
            }
            return true
        }
        if name.hasPrefix(Self.reaction) {
            let key = String(name.dropFirst(Self.reaction.count))
            if let id = Int64(key) { customs[id].map { _ = draw($0, canvas, rect) } } else if let screen { draw(key, canvas, rect, on: screen) }
            return true
        }
        if name.hasPrefix(Self.button) {
            let key = String(name.dropFirst(Self.button.count))
            screen?.symbol(player?.key == key && player?.state == .playing ? "client.pause" : "client.play", canvas, rect)
            return true
        }
        guard name.hasPrefix(Self.prefix) else { return false }
        let key = name.dropFirst(Self.prefix.count).prefix { $0 != ":" }
        if let item = items[String(key)], !draw(item, canvas, rect, player: player?.name == name ? player : nil), item.kind != .sticker {
            canvas.fill(rect, Ink(0.5, 0.5, 0.5, 0.25))
        }
        return true
    }

    private func draw(_ glyph: String, _ canvas: Canvas, _ rect: CGRect, on screen: Screen) {
        let trial = screen.text([ClientRun(text: glyph, size: Double(rect.height), color: "text").span(screen)]).size
        guard trial.width > 0 else { return }
        let block = screen.text([ClientRun(text: glyph, size: Double(rect.height * min(1, rect.width / trial.width)), color: "text").span(screen)])
        canvas.text(block, x: Double(rect.minX), y: Double(rect.midY - block.size.height / 2), width: Double(rect.width), align: .center)
    }

    @discardableResult
    private func draw(_ item: ClientItem, _ canvas: Canvas, _ rect: CGRect, player: ClientPlayer? = nil, tint: Ink? = nil) -> Bool {
        let radii = item.kind == .round ? Radii(Double(rect.width) / 2) : Radii(), edge = Double(max(rect.width, rect.height)) * Screen.scale
        if let player, player.film.draw(canvas, rect, radii, at: Int64(player.position * 1_000_000)) { return true }
        if item.isLooping, item.bytes <= Self.loopLimit, let motion = item.motion,
           films.draw("\(item.key) \(Int(edge))", canvas, rect, radii, tint: tint, open: { pictures.file(motion).flatMap { Self.session($0, edge: edge) } }) { return true }
        let image = item.still.flatMap { pictures.image($0, edge: edge) }
        guard let frame = item.stillFrame(image, thumbnail: item.tiny.flatMap(pictures.tiny), tint: tint) else { return false }
        frame.image.draw(canvas, rect, radii, tint: frame.tint)
        return true
    }

    private static func session(_ path: String, edge: Double) -> PlaybackSession? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? NSNumber, size.int64Value > 0 else { return nil }
        return PlaybackSession(size: size.int64Value, edge: Int(edge.rounded(.up)), rate: 30, source: PlaybackSession.file(path))
    }

    func toggle(_ item: ClientItem) {
        guard let message = item.message, let motion = item.motion else { return }
        if let player, player.key == item.key, player.message == message { return player.toggle() }
        let edge = Double(max(item.size.width, item.size.height)) * Screen.scale, path = account.postbox.mediaBox.completedResourcePath(motion.resource)
        guard let session = path.map({ Self.session($0, edge: edge) }) ?? stream(motion, item.bytes, edge: edge) else { return }
        player = nil
        player = ClientPlayer(session, item: item, message: message, changed: { [weak self] in self?.report() }, ended: { [weak self] in self?.stop() })
        if item.kind == .voice || item.kind == .round { let _ = engine.messages.markMessageContentAsConsumedInteractively(messageId: message).start() }
        report()
        changed?()
    }

    var sound: Signal<ClientSound, NoError> { sounds.get() }

    func resume(_ key: String) -> Bool {
        guard let player, ClientStorage.key(player.message) == key else { return false }
        player.toggle()
        return true
    }

    private func report() {
        sounds.set(ClientSound(message: player?.message, isPlaying: player?.state == .playing))
        advanced?()
    }

    func stop() {
        guard player != nil else { return }
        player = nil
        report()
        changed?()
        loom_host_redraw()
    }

    private func stream(_ source: ClientResource, _ size: Int64, edge: Double) -> PlaybackSession? {
        guard size > 0 else { return nil }
        let box = account.postbox.mediaBox
        return PlaybackSession(size: size, edge: Int(edge.rounded(.up)), rate: 30) { [disposables] range, completion in
            let fetch = source.fetch(box, range: (range, .elevated)).start()
            disposables.add(fetch)
            let read = box.resourceData(source.resource, size: size, in: range, mode: .complete) |> filter { $0.1 } |> take(1) |> map { Optional($0.0) } |> timeout(60, queue: .mainQueue(), alternate: .single(nil))
            disposables.add(read.start(next: { data in
                disposables.remove(fetch)
                completion(data)
            }))
        }
    }
}
