import AlbumGeometry
import Foundation
import ImageDecodeIsolated
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

public final class Attachments {
    public enum Refusal: Error, Equatable {
        case noPicker
        case unreadable(String)
        case notAPhoto(URL)
        case tooLarge(Int64)
        case failed(String)
    }

    public struct Item {
        public let id: Int64
        public let name: String
        public fileprivate(set) var ready: Attachment?
    }

    public var changed: ((PeerAndThreadId) -> Void)?
    public var refused: ((Refusal, PeerAndThreadId) -> Void)?
    public var maximumBytes: Int64 = 4000 << 19
    private let maker: AttachmentMaker
    private let panels: () -> PlatformFilePanels
    private let pasted: URL
    private let queue = DispatchQueue(label: "org.telegram.client.uploads")
    private var items: [PeerAndThreadId: [Item]] = [:]
    private var panel: PlatformPanel?
    private var isChoosing = false

    public init(_ box: MediaBox, photos: ImageDecodeIsolatedClient = ImageDecodeIsolatedClient(), panels: @escaping @autoclosure () -> PlatformFilePanels = Platform.current.filePanels) {
        let folder = URL(fileURLWithPath: box.basePath, isDirectory: true).appendingPathComponent("outgoing", isDirectory: true)
        maker = AttachmentMaker(box: box, photos: photos, folder: folder)
        self.panels = panels
        pasted = folder.deletingLastPathComponent().appendingPathComponent("pasted", isDirectory: true)
        queue.async { [pasted] in for old in [folder, pasted] { try? FileManager.default.removeItem(at: old) } }
    }

    public func items(_ place: PeerAndThreadId) -> [Item] { items[place] ?? [] }

    public func choose(for place: PeerAndThreadId, asPhotos: Bool) {
        guard !isChoosing else { return }
        isChoosing = true
        let request = PlatformOpenPanelRequest(allowsMultipleSelection: true, allowedContentTypeIdentifiers: asPhotos ? ["public.image"] : nil)
        panel = panels().open(request, host: .floating) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                (self.panel, self.isChoosing) = (nil, false)
                switch result {
                case let .chosen(files): self.add(files, to: place, asPhotos: asPhotos)
                case .cancelled: break
                case .failed: self.refused?(.noPicker, place)
                }
            }
        }
    }

    public func add(_ files: [URL], to place: PeerAndThreadId, asPhotos: Bool) {
        for file in files { prepare(file.lastPathComponent, for: place, asPhoto: asPhotos) { .success(file) } }
        changed?(place)
    }

    public func add(_ picture: Data, name: String, to place: PeerAndThreadId) {
        let folder = pasted.appendingPathComponent(UUID().uuidString, isDirectory: true)
        prepare(name, for: place, asPhoto: true) {
            let file = folder.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try picture.write(to: file)
                return .success(file)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                return .failure(.failed(error.localizedDescription))
            }
        }
        changed?(place)
    }

    public func release(_ file: URL) { queue.async { [pasted] in Self.release(file, pasted) } }

    private static func release(_ file: URL, _ pasted: URL) {
        let folder = file.deletingLastPathComponent()
        if folder.deletingLastPathComponent().path == pasted.path { try? FileManager.default.removeItem(at: folder) }
    }

    private func prepare(_ name: String, for place: PeerAndThreadId, asPhoto: Bool, _ source: @escaping () -> Result<URL, Refusal>) {
        let id = Int64.random(in: 1 ... .max)
        items[place, default: []].append(Item(id: id, name: name, ready: nil))
        queue.async { [weak self, maker, maximumBytes, pasted] in
            let result = source().flatMap { file in
                let made = maker.make(file, id: id, asPhoto: asPhoto, limit: maximumBytes)
                if case .failure(.notAPhoto) = made { return made }
                Self.release(file, pasted)
                return made
            }
            DispatchQueue.main.async { self?.finish(id, place, result) }
        }
    }

    private func finish(_ id: Int64, _ place: PeerAndThreadId, _ result: Result<Attachment, Refusal>) {
        guard let index = items[place]?.firstIndex(where: { $0.id == id }) else {
            switch result {
            case let .success(made): discard(made)
            case let .failure(.notAPhoto(file)): release(file)
            case .failure: break
            }
            return
        }
        switch result {
        case let .success(made): items[place]?[index].ready = made
        case let .failure(reason):
            items[place]?.remove(at: index)
            refused?(reason, place)
        }
        changed?(place)
    }

    public func remove(_ id: Int64, from place: PeerAndThreadId) {
        guard let index = items[place]?.firstIndex(where: { $0.id == id }), let item = items[place]?.remove(at: index) else { return }
        item.ready.map(discard)
        changed?(place)
    }

    public func clear(_ peer: PeerId) { items.keys.filter { $0.peerId == peer }.forEach(clear) }

    public func clear(_ place: PeerAndThreadId) {
        guard let dropped = items.removeValue(forKey: place) else { return }
        dropped.compactMap(\.ready).forEach(discard)
        changed?(place)
    }

    public func file(_ made: Attachment) -> URL { maker.copy(made.id) }

    public func forget(_ media: [Media]) {
        let sent = media.compactMap { ($0 as? TelegramMediaFile)?.resource ?? ($0 as? TelegramMediaImage)?.representations.last?.resource }.filter { $0 is LocalFileMediaResource }
        if !sent.isEmpty { let _ = maker.box.removeCachedResources(sent.map(\.id), force: true).start() }
    }

    private func discard(_ made: Attachment) {
        queue.async { [maker] in try? FileManager.default.removeItem(at: maker.copy(made.id)) }
    }

    public func take(_ place: PeerAndThreadId) -> [Attachment]? {
        let held = items(place), ready = held.compactMap(\.ready)
        guard ready.count == held.count else { return nil }
        for made in ready { maker.box.moveResourceData(made.resource.id, fromTempPath: maker.copy(made.id).path) }
        items[place] = nil
        changed?(place)
        return ready
    }

    private static func batches(_ attachments: [Attachment]) -> [Range<Int>] {
        ChatAlbumGrid.batches(attachments) { $0.photo != nil && $1.photo != nil }
    }

    public static func exceedsSlowMode(_ attachments: [Attachment], forwards: Int) -> Bool { batches(attachments).count + forwards > 1 }

    public static func messages(_ attachments: [Attachment], caption: String, entities: [MessageTextEntity] = [], threadId: Int64?, reply: MessageId?) -> [EnqueueMessage] {
        let subject = reply.map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) }
        var messages: [EnqueueMessage] = []
        messages.reserveCapacity(attachments.count)
        for batch in batches(attachments) {
            let group = batch.count > 1 ? Int64.random(in: 1 ... .max) : nil
            for index in batch {
                let attributes: [MessageAttribute] = index == 0 && !entities.isEmpty ? [TextEntitiesMessageAttribute(entities: entities)] : []
                messages.append(.message(text: index == 0 ? caption : "", attributes: attributes, inlineStickers: [:], mediaReference: .standalone(media: attachments[index].media), threadId: threadId,
                                         replyToMessageId: batch.lowerBound == 0 ? subject : nil, replyToStoryId: nil, localGroupingKey: group, correlationId: nil, bubbleUpEmojiOrStickersets: []))
            }
        }
        return messages
    }
}
