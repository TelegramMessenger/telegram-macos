import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

private let expiredMediaQueue = Queue(name: "ExpiredMedia", qos: .background)

private extension Transaction {
    func isExpired(_ entry: StorageBox.Entry) -> Bool {
        let users = entry.references.filter { $0.peerId != 0 }
        return !users.isEmpty && users.allSatisfy { user in
            let id = MessageId(peerId: PeerId(user.peerId), namespace: Int32(user.messageNamespace), id: user.messageId)
            return id.peerId.namespace == Namespaces.Peer.CloudUser && getMessage(id)?.media.contains { $0 is TelegramMediaExpiredContent } == true
        }
    }
}

public extension Postbox {
    func removeExpiredMedia(after page: Data? = nil) -> Signal<Never, NoError> {
        let box = mediaBox, register = box.storageBox, files = FileManager.default, previews = box.basePath + "/cache/"
        return register.enumerateItems(startingWith: page, limit: 200) |> mapToSignal { ids, next in
            register.get(ids: ids)
            |> mapToSignal { entries in self.transaction { transaction in entries.filter(transaction.isExpired).map { MediaResourceId(String(decoding: $0.id, as: UTF8.self)) } } }
            |> mapToSignal { $0.isEmpty ? .single([]) : box.removeCachedResourcesWithResult($0) }
            |> deliverOn(expiredMediaQueue)
            |> mapToSignal { removed in
                let names = Set(removed.map(\.stringRepresentation))
                register.remove(ids: names.map { Data($0.utf8) })
                for name in next == nil || !names.isEmpty ? (try? files.contentsOfDirectory(atPath: previews)) ?? [] : [] {
                    let id = String(name.prefix { $0 != ":" }), file = box.basePath + "/" + id
                    if names.contains(id) || id.hasPrefix("secret-file-") && (fileSize(file) ?? fileSize(file + "_partial") ?? 0) == 0 { try? files.removeItem(atPath: previews + name) }
                }
                return next.map { self.removeExpiredMedia(after: $0) } ?? .complete()
            }
        }
    }
}
