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

    public var changed: ((PeerId) -> Void)?
    public var refused: ((Refusal, PeerId) -> Void)?
    public var maximumBytes: Int64 = 4000 << 19
    private let maker: AttachmentMaker
    private let panels: () -> PlatformFilePanels
    private let queue = DispatchQueue(label: "org.telegram.client.uploads")
    private var items: [PeerId: [Item]] = [:]
    private var panel: PlatformPanel?
    private var isChoosing = false

    public init(_ box: MediaBox, photos: ImageDecodeIsolatedClient = ImageDecodeIsolatedClient(), panels: @escaping @autoclosure () -> PlatformFilePanels = Platform.current.filePanels) {
        let folder = URL(fileURLWithPath: box.basePath, isDirectory: true).appendingPathComponent("outgoing", isDirectory: true)
        maker = AttachmentMaker(box: box, photos: photos, folder: folder)
        self.panels = panels
        queue.async { try? FileManager.default.removeItem(at: folder) }
    }

    public func items(_ peer: PeerId) -> [Item] { items[peer] ?? [] }

    public func choose(for peer: PeerId, asPhotos: Bool) {
        guard !isChoosing else { return }
        isChoosing = true
        let request = PlatformOpenPanelRequest(allowsMultipleSelection: true, allowedContentTypeIdentifiers: asPhotos ? ["public.image"] : nil)
        panel = panels().open(request, host: .floating) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                (self.panel, self.isChoosing) = (nil, false)
                switch result {
                case let .chosen(files): self.add(files, to: peer, asPhotos: asPhotos)
                case .cancelled: break
                case .failed: self.refused?(.noPicker, peer)
                }
            }
        }
    }

    public func add(_ files: [URL], to peer: PeerId, asPhotos: Bool) {
        for file in files {
            let id = Int64.random(in: 1 ... .max)
            items[peer, default: []].append(Item(id: id, name: file.lastPathComponent, ready: nil))
            queue.async { [weak self, maker, maximumBytes] in
                let result = maker.make(file, id: id, asPhoto: asPhotos, limit: maximumBytes)
                DispatchQueue.main.async { self?.finish(id, peer, result) }
            }
        }
        changed?(peer)
    }

    private func finish(_ id: Int64, _ peer: PeerId, _ result: Result<Attachment, Refusal>) {
        guard let index = items[peer]?.firstIndex(where: { $0.id == id }) else {
            if case let .success(made) = result { discard(made) }
            return
        }
        switch result {
        case let .success(made): items[peer]?[index].ready = made
        case let .failure(reason):
            items[peer]?.remove(at: index)
            refused?(reason, peer)
        }
        changed?(peer)
    }

    public func remove(_ id: Int64, from peer: PeerId) {
        guard let index = items[peer]?.firstIndex(where: { $0.id == id }), let item = items[peer]?.remove(at: index) else { return }
        item.ready.map(discard)
        changed?(peer)
    }

    public func clear(_ peer: PeerId) {
        guard let dropped = items.removeValue(forKey: peer) else { return }
        dropped.compactMap(\.ready).forEach(discard)
        changed?(peer)
    }

    public func file(_ made: Attachment) -> URL { maker.copy(made.id) }

    public func forget(_ media: [Media]) {
        let sent = media.compactMap { ($0 as? TelegramMediaFile)?.resource ?? ($0 as? TelegramMediaImage)?.representations.last?.resource }.filter { $0 is LocalFileMediaResource }
        if !sent.isEmpty { let _ = maker.box.removeCachedResources(sent.map(\.id), force: true).start() }
    }

    private func discard(_ made: Attachment) {
        queue.async { [maker] in try? FileManager.default.removeItem(at: maker.copy(made.id)) }
    }

    public func take(_ peer: PeerId) -> [Attachment]? {
        let held = items(peer), ready = held.compactMap(\.ready)
        guard ready.count == held.count else { return nil }
        for made in ready { maker.box.moveResourceData(made.resource.id, fromTempPath: maker.copy(made.id).path) }
        items[peer] = nil
        changed?(peer)
        return ready
    }

    private static func batches(_ attachments: [Attachment]) -> [Range<Int>] {
        ChatAlbumGrid.batches(attachments) { $0.photo != nil && $1.photo != nil }
    }

    public static func exceedsSlowMode(_ attachments: [Attachment], forwards: Int) -> Bool { batches(attachments).count + forwards > 1 }

    public static func messages(_ attachments: [Attachment], caption: String, entities: [MessageTextEntity] = [], reply: MessageId?) -> [EnqueueMessage] {
        let subject = reply.map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) }
        var messages: [EnqueueMessage] = []
        messages.reserveCapacity(attachments.count)
        for batch in batches(attachments) {
            let group = batch.count > 1 ? Int64.random(in: 1 ... .max) : nil
            for index in batch {
                let attributes: [MessageAttribute] = index == 0 && !entities.isEmpty ? [TextEntitiesMessageAttribute(entities: entities)] : []
                messages.append(.message(text: index == 0 ? caption : "", attributes: attributes, inlineStickers: [:], mediaReference: .standalone(media: attachments[index].media), threadId: nil,
                                         replyToMessageId: batch.lowerBound == 0 ? subject : nil, replyToStoryId: nil, localGroupingKey: group, correlationId: nil, bubbleUpEmojiOrStickersets: []))
            }
        }
        return messages
    }
}
