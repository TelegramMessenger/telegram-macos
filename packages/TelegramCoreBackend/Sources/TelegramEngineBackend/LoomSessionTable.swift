import SwiftSignalKit

final class LoomSessionTable<Session> {
    private var entries: [ObjectIdentifier: (host: Weak<AnyObject>, session: Session)] = [:]
    func object(forKey host: AnyObject) -> Session? { entries[ObjectIdentifier(host)].flatMap { $0.host.value === host ? $0.session : nil } }
    func removeObject(forKey host: AnyObject) { entries[ObjectIdentifier(host)] = nil }
    func setObject(_ session: Session, forKey host: AnyObject) {
        entries = entries.filter { $0.value.host.value != nil }
        entries[ObjectIdentifier(host)] = (Weak(host), session)
    }
}
