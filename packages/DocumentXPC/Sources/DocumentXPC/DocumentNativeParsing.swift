import DocumentMessages
import Foundation
import DocumentRecords

public extension DocumentClient {
    @discardableResult
    func parseContact(data: Data, completion: @escaping (DocumentContact?) -> Void) -> DocumentCancellation {
        parseNative(data: data, kind: .contact, decode: DocumentContactWire.decode, completion: completion)
    }

    func cachedContact(vCard: String) -> DocumentContact? {
        guard vCard.utf8.prefix(DocumentLimits.maximumContactBytes + 1).count <= DocumentLimits.maximumContactBytes else { return nil }
        return contactCache.value(for: Data(vCard.utf8))
    }

    @discardableResult
    func parseContact(vCard: String, completion: @escaping (DocumentContact?) -> Void) -> DocumentCancellation {
        guard vCard.utf8.prefix(DocumentLimits.maximumContactBytes + 1).count <= DocumentLimits.maximumContactBytes else {
            return deliver(nil, to: completion)
        }
        let data = Data(vCard.utf8)
        if let value = contactCache.value(for: data) { return deliver(value, to: completion) }
        return contactRequests.parse(data, start: { reply in
            if let value = contactCache.value(for: data) { return deliver(value, to: reply) }
            return parseContact(data: data) { [weak self] value in
                self?.contactCache.store(value, for: data)
                reply(value)
            }
        }, rejected: { [callbacks] in callbacks.async(execute: $0) }, completion: completion)
    }

    func prefetchContact(message: String, vCard: String) -> DocumentContactPreview {
        contactPrefetcher.prepare(message: message, vCard: vCard, parse: { [weak self] vCard, reply in
            guard let self else { reply(nil); return DocumentCancellation() }
            return self.parseContact(vCard: vCard, completion: reply)
        }, keepWarm: { [weak self] in self?.keepWarm(prewarm: false) ?? DocumentCancellation() })
    }
}
