import Foundation
import LoomCore
import LoomTelegram

public enum LoomStoreLibrary {
    public static let declaration = LoomTelegramLibraries.store

    public static func make(_ space: LoomStoreSpace) -> LoomLibraries {
        let l = LoomLibraries([declaration])
        l.implement("store.get") { args in
            guard case let .string(key)? = args.first else { return .null }
            return space.get(key) ?? .null
        }
        l.implement("store.keys") { args in
            let prefix: String
            if case let .string(p)? = args.first { prefix = p } else { prefix = "" }
            return .list(space.keys(prefix: prefix).map { .string($0) })
        }
        l.implement("store.usage") { _ in
            let u = space.usage()
            return .record(LoomRecord(["bytes": .int(u.bytes), "keys": .int(u.keys), "maxBytes": .int(u.maxBytes), "maxKeys": .int(u.maxKeys)]))
        }
        l.implementAction("store.set") { args, call in
            guard args.count == 2, case let .string(key) = args[0] else { return report(call, .key, nil) }
            space.apply([.set(key, args[1])]) { report(call, $0, $1) }
        }
        l.implementAction("store.remove") { args, call in
            guard case let .string(key)? = args.first else { return report(call, .key, nil) }
            space.apply([.remove(key)]) { report(call, $0, $1) }
        }
        l.implementAction("store.clear") { _, call in
            space.apply([.clear]) { report(call, $0, $1) }
        }
        l.implementAsync("store.flush") { _, call in
            space.flush { ok in
                if ok {
                    call.reply(.bool(true))
                } else {
                    call.fail(.string(LoomStoreError.unavailable.rawValue))
                }
            }
        }
        l.implementSource("store.watch") { args, _, emit in
            guard case let .string(key)? = args.first else { return {} }
            let fallback: Value? = args.count > 1 ? args[1] : nil
            var last: Value?
            var delivered = false
            let deliver = {
                let value = space.get(key) ?? fallback
                guard let value else {
                    if delivered, last != nil {
                        last = nil
                        emit(.null)
                    }
                    return
                }
                guard !delivered || last != value else { return }
                delivered = true
                last = value
                emit(value)
            }
            var cancelled = false
            let observation = space.observe(key) { _ in if !cancelled { deliver() } }
            if space.isReady {
                deliver()
            } else {
                space.prepare { DispatchQueue.main.async { if !cancelled { deliver() } } }
            }
            return {
                cancelled = true
                observation.cancel()
            }
        }
        return l
    }

    private static func report(_ call: LoomCall, _ error: LoomStoreError, _ key: String?) {
        let send = { call.send("storeError", [.string(error.rawValue), key.map { .string($0) } ?? .null]) }
        if Thread.isMainThread { send() } else { DispatchQueue.main.async(execute: send) }
    }
}
