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
    private let queue = DispatchQueue(label: "org.telegram.client.uploads")
    private var items: [PeerAndThreadId: [Item]] = [:]
    private var panel: PlatformPanel?
    private var isChoosing = false

    public init(_ box: MediaBox, photos: ImageDecodeIsolatedClient = ImageDecodeIsolatedClient(), panels: @escaping @autoclosure () -> PlatformFilePanels = Platform.current.filePanels) {
        let folder = URL(fileURLWithPath: box.basePath, isDirectory: true).appendingPathComponent("outgoing", isDirectory: true)
        maker = AttachmentMaker(box: box, photos: photos, folder: folder)
        self.panels = panels
        queue.async { try? FileManager.default.removeItem(at: folder) }
    }

    public func items(_ place: PeerAndThreadId) -> [Item] { items[place] ?? [] }

    public func choose(for place: PeerAndThreadId, asPhotos: Bool) {
        open(isMultiple: true, asPhotos: asPhotos) { [weak self] files in files.map { self?.add($0, to: place, asPhotos: asPhotos) } ?? self?.refused?(.noPicker, place) }
    }

    public func choosePhoto(_ done: @escaping (Result<Attachment, Refusal>) -> Void) {
        open(isMultiple: false, asPhotos: true) { [weak self, maker, maximumBytes] files in
            guard let self, let files else { return done(.failure(.noPicker)) }
            guard let file = files.first else { return }
            self.queue.async {
                let result = maker.make(file, id: Int64.random(in: 1 ... .max), asPhoto: true, limit: maximumBytes)
                DispatchQueue.main.async {
                    guard case let .success(made) = result, made.photo == nil else { return done(result) }
                    self.discard(made)
                    done(.failure(.notAPhoto(file)))
                }
            }
        }
    }

    private func open(isMultiple: Bool, asPhotos: Bool, _ done: @escaping ([URL]?) -> Void) {
        guard !isChoosing else { return }
        isChoosing = true
        let request = PlatformOpenPanelRequest(allowsMultipleSelection: isMultiple, allowedContentTypeIdentifiers: asPhotos ? ["public.image"] : nil)
        panel = panels().open(request, host: .floating) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                (self.panel, self.isChoosing) = (nil, false)
                switch result {
                case let .chosen(files): done(files)
                case .cancelled: break
                case .failed: done(nil)
                }
            }
        }
    }

    public func add(_ files: [URL], to place: PeerAndThreadId, asPhotos: Bool) {
        for file in files {
            let id = Int64.random(in: 1 ... .max)
            items[place, default: []].append(Item(id: id, name: file.lastPathComponent, ready: nil))
            queue.async { [weak self, maker, maximumBytes] in
                let result = maker.make(file, id: id, asPhoto: asPhotos, limit: maximumBytes)
                DispatchQueue.main.async { self?.finish(id, place, result) }
            }
        }
        changed?(place)
    }

    private func finish(_ id: Int64, _ place: PeerAndThreadId, _ result: Result<Attachment, Refusal>) {
        guard let index = items[place]?.firstIndex(where: { $0.id == id }) else {
            if case let .success(made) = result { discard(made) }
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

    public func discard(_ made: Attachment) {
        queue.async { [maker] in try? FileManager.default.removeItem(at: maker.copy(made.id)) }
    }

    public func keep(_ made: Attachment) { maker.box.moveResourceData(made.resource.id, fromTempPath: maker.copy(made.id).path) }

    public func take(_ place: PeerAndThreadId) -> [Attachment]? {
        let held = items(place), ready = held.compactMap(\.ready)
        guard ready.count == held.count else { return nil }
        ready.forEach(keep)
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
