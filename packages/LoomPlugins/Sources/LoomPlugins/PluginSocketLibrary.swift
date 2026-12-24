import LoomCore
import Foundation

extension LoomPluginSession {
    func installSockets(_ libraries: LoomLibraries) {
        libraries.implementSource("socket.connect") { [weak self] args, _, emit in
            guard let self else { return {} }
            return self.connectSocket(args, emit: emit)
        }
        libraries.implementAction("socket.send") { [weak self] args, _ in
            guard let self, args.count > 1, let name = args[0].asString else { return }
            self.socketHub?.socket(owner: self, name: name)?.send(args[1]) { _ in }
        }
        libraries.implementAsync("socket.send") { [weak self] args, call in
            guard let self, args.count > 1, let name = args[0].asString,
                  let socket = self.socketHub?.socket(owner: self, name: name) else { call.reply(.bool(false)); return }
            socket.send(args[1]) { call.reply(.bool($0)) }
        }
        libraries.implementAction("socket.close") { [weak self] args, _ in
            guard let self, let name = args.first?.asString else { return }
            self.socketHub?.socket(owner: self, name: name)?.closeByPlugin()
        }
    }

    private func connectSocket(_ args: [Value], emit: @escaping (Value) -> Void) -> () -> Void {
        let name = args.first?.asString ?? ""
        let raw = args.count > 1 ? args[1].asString ?? "" : ""
        let format = args.count > 2 ? args[2].asString ?? "text" : "text"
        let refuse: (String) -> () -> Void = { reason in
            emit(.record(["state": .string("closed"), "reason": .string(reason), "code": .int(0), "attempt": .int(0), "retryIn": .int(0),
                          "messages": .list([]), "last": .null, "received": .int(0)]))
            return {}
        }
        guard let hub = socketHub, !context.point.background else { return refuse("unavailable") }
        guard LoomPluginSocketURL.validName(name), format == "text" || format == "json" else { return refuse("invalid") }
        guard !hub.named(owner: self, name: name) else { return refuse("duplicateName") }
        let url: URL?
        if raw.isEmpty {
            url = nil
        } else {
            guard let parsed = LoomPluginSocketURL.url(raw), let host = parsed.host else { return refuse("invalidURL") }
            guard manifest.socketAllowlist.contains(host) else { return refuse("undeclared") }
            url = parsed
        }
        let grant = url?.host.map { LoomPluginManifest.socketPermission + ":" + $0 } ?? ""
        let socket = LoomPluginSocket(hub: hub, owner: self, pluginID: id, name: name, url: url, json: format == "json",
                                      allowed: { [weak self] in self?.allows(grant) == true }, emit: emit)
        hub.add(socket)
        if url != nil {
            guard hub.count(plugin: id) < LoomPluginSocketLimits.perPlugin else {
                socket.refuse("limit")
                return { socket.stop() }
            }
            guard authorize(grant, "socket.connect") else {
                socket.refuse("denied")
                return { socket.stop() }
            }
        }
        socket.start()
        return { socket.stop() }
    }
}
