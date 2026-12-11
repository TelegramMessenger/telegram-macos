import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import MtProtoKit
import Localization
import TelegramContext
import ModalAlerts
import ProxyUtils
import LoomCore

enum ProxyAlertLoomLibrary {
    static let checkStatusLink = "check://status"

    static func data(server: ProxyServerSettings, status: ProxyServerStatus?, onEvent: @escaping (String, [Value]) -> Void) -> ModalAlertData {
        var info = L.proxy.forceEnableText
        if case .mtp = server.connection {
            info += "\n\n" + L.proxy.forceEnableMTPDesc
        } else if case .web = server.connection {
            info += "\n\n" + L.proxySettings.webWarningText
        }
        return ModalAlertData(
            title: L.proxySettings.title,
            info: info,
            ok: L.proxy.forceEnableConnect,
            options: [],
            mode: .alert,
            footer: ModalAlertData.Footer.table(id: AnyHashable(statusId(status)), rows: rows(server: server, status: status), titleColor: .secondary, onEvent: onEvent)
        )
    }

    static func isCheckStatusEvent(_ name: String, _ args: [Value]) -> Bool {
        return name == "link" && args.first?.asString == checkStatusLink
    }

    static func rows(server: ProxyServerSettings, status: ProxyServerStatus?) -> [ModalAlertData.TableRow] {
        var rows = [ModalAlertData.TableRow(title: L.proxy.server, value: server.webProxyAddress ?? server.host)]
        if server.webProxyAddress == nil {
            rows.append(ModalAlertData.TableRow(title: L.proxy.port, value: "\(server.port)"))
        }
        switch server.connection {
        case let .socks5(username, password):
            if let username, !username.isEmpty {
                rows.append(ModalAlertData.TableRow(title: L.proxy.username, value: username))
            }
            if let password, !password.isEmpty {
                rows.append(ModalAlertData.TableRow(title: L.proxy.password, value: password))
            }
        case let .mtp(secret):
            let value = MTProxySecret.parseData(secret)?.serializeToString() ?? ""
            rows.append(ModalAlertData.TableRow(title: L.proxySettings.secret, value: value))
        case .web:
            break
        }
        rows.append(statusRow(server: server, status: status))
        return rows
    }

    static func statusRow(server: ProxyServerSettings, status: ProxyServerStatus?) -> ModalAlertData.TableRow {
        let label = L.proxy.status
        if case .web = server.connection {
            return ModalAlertData.TableRow(title: label, value: L.proxySettings.webNotTested, valueColor: .secondary)
        }
        guard let status else {
            return ModalAlertData.TableRow(title: label, value: L.proxy.checkStatus, link: checkStatusLink)
        }
        switch status {
        case .checking:
            return ModalAlertData.TableRow(title: label, value: L.proxySettings.itemChecking + "...", valueColor: .secondary)
        case .notAvailable:
            return ModalAlertData.TableRow(title: label, value: L.proxySettings.itemNeverConnected, valueColor: .red)
        case let .available(ping):
            return ModalAlertData.TableRow(title: label, value: L.proxy.alertPing("\(Int(ping * 1000))"))
        }
    }

    static func statusId(_ status: ProxyServerStatus?) -> String {
        guard let status else {
            return "none"
        }
        switch status {
        case .checking:
            return "checking"
        case .notAvailable:
            return "notAvailable"
        case let .available(ping):
            return "available_\(ping)"
        }
    }

    static func checkStatus(context: any AccountContextProtocol, server: ProxyServerSettings) -> Signal<ProxyServerStatus, NoError> {
        let settings: MTSocksProxySettings
        switch server.connection {
        case let .socks5(username, password):
            settings = MTSocksProxySettings(ip: server.host, port: UInt16(clamping: server.port), username: username, password: password, secret: nil)
        case let .mtp(secret):
            settings = MTSocksProxySettings(ip: server.host, port: UInt16(clamping: server.port), username: nil, password: nil, secret: secret)
        case .web:
            return .single(.notAvailable)
        }

        return Signal { subscriber in
            subscriber.putNext(.checking)
            let disposable = MTProxyConnectivity.pingProxy(with: context.account.network.context, datacenterId: context.account.network.datacenterId, settings: settings).start(next: { result in
                if let result = result as? MTProxyConnectivityStatus {
                    subscriber.putNext(result.reachable ? .available(result.roundTripTime) : .notAvailable)
                }
            })
            return ActionDisposable {
                disposable?.dispose()
            }
        }
    }
}

final class ProxyAlertSession {
    private let context: any AccountContextProtocol
    private let server: ProxyServerSettings
    private let statusDisposable = MetaDisposable()
    private var updateData: ((ModalAlertData) -> Void)?

    init(context: any AccountContextProtocol, server: ProxyServerSettings) {
        self.context = context
        self.server = server
    }

    deinit {
        statusDisposable.dispose()
    }

    func initialData() -> ModalAlertData {
        return makeData(status: nil)
    }

    func takeUpdate(_ update: @escaping (ModalAlertData) -> Void) {
        updateData = update
    }

    func finish() {
        statusDisposable.dispose()
        updateData = nil
    }

    private func makeData(status: ProxyServerStatus?) -> ModalAlertData {
        return ProxyAlertLoomLibrary.data(server: server, status: status, onEvent: { [weak self] name, args in
            if ProxyAlertLoomLibrary.isCheckStatusEvent(name, args) {
                self?.requestCheck()
            }
        })
    }

    private func requestCheck() {
        let server = self.server
        let header: String
        let information: String
        let ok: String
        if case .web = server.connection {
            header = L.proxySettings.webWarningTitle
            information = L.proxySettings.webWarningText
            ok = L.proxySettings.webWarningEnable
        } else {
            header = L.proxy.warning
            information = L.proxy.warningInfo
            ok = L.proxy.proceed
        }
        verifyAlert_button(for: context.window, header: header, information: information, ok: ok, successHandler: { [weak self] _ in
            if case .web = server.connection {
                return
            }
            self?.runCheck()
        })
    }

    private func runCheck() {
        statusDisposable.set((ProxyAlertLoomLibrary.checkStatus(context: context, server: server)
            |> deliverOnMainQueue).start(next: { [weak self] status in
                guard let self else {
                    return
                }
                self.updateData?(self.makeData(status: status))
            }))
    }
}
