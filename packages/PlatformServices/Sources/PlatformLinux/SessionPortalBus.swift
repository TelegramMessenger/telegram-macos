#if !os(Windows)
import Foundation
import PlatformServices

public final class SessionPortalBus: PortalBus {
    private static let service = "org.freedesktop.portal.Desktop"
    private static let requestInterface = "org.freedesktop.portal.Request"
    private let connection: DBusConnection

    public init(_ connection: DBusConnection) { self.connection = connection }

    public var uniqueName: String { connection.uniqueName }

    public func onResponse(handle: String, _ handler: @escaping (PortalFileChooserResponse) -> Void) -> PlatformObservation {
        connection.observe(sender: Self.service, path: handle, interface: Self.requestInterface, member: "Response") { body in
            guard body.count == 2, case let .uint32(code) = body[0] else { return handler(PortalFileChooserResponse(code: .max, uris: [])) }
            handler(PortalFileChooserResponse(code: code, uris: body[1]["uris"]?.elements?.compactMap(\.text) ?? []))
        }
    }

    public func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation {
        connection.observeLoss(of: Self.service, handler)
    }

    public func send(_ request: PortalFileChooserRequest, reply: @escaping (String?) -> Void) {
        connection.call(Self.service, path: "/org/freedesktop/portal/desktop", interface: "org.freedesktop.portal.FileChooser",
                        member: request.method.rawValue, request.arguments) { reply((try? $0.get())?.first?.text) }
    }

    public func close(handle: String) {
        connection.call(Self.service, path: handle, interface: Self.requestInterface, member: "Close")
    }
}
#endif

extension PortalFileChooserRequest {
    var arguments: [DBusValue] {
        [.string(parent), .string(title), .dictionary(options.mapValues { option in
            switch option {
            case let .string(text): return .string(text)
            case let .flag(value): return .bool(value)
            case let .path(bytes): return .array(of: "y", bytes.map(DBusValue.byte))
            case let .filters(filters): return .array(of: "(sa(us))", filters.map { filter in
                .structure([.string(filter.name), .array(of: "(us)", filter.rules.map { rule in
                    switch rule {
                    case let .glob(pattern): return .structure([.uint32(0), .string(pattern)])
                    case let .mimeType(type): return .structure([.uint32(1), .string(type)])
                    }
                })])
            })
            }
        })]
    }
}
