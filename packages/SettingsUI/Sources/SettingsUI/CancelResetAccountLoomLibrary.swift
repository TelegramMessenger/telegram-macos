import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import PhoneNumberUtils
import LoomCore
import LoomTelegram
import LoomUI

public enum CancelResetAccountLoom {
    public static func state(phone: String) -> [String: Value] {
        ["phone": .string(formatPhoneNumber(phone.hasPrefix("+") ? phone : "+\(phone)"))]
    }

    public static func libraries(context: any AccountContextProtocol, phone: String, data: CancelAccountResetData) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = CancelResetAccountLoomStore(context: context, phone: phone, data: data)
        libraries.implementSource("accountReset.code") { _, _, update in
            store.subscribe(update)
        }
        libraries.implementAction("accountReset.requestNext") { _, _ in
            store.requestNext()
        }
        libraries.implementAction("accountReset.cancel") { args, call in
            guard args.count == 1 else { return }
            let event = args[0].text
            let code = (call.origin as? LoomView)?.secretField("accountReset.code").text ?? ""
            store.cancel(String(code.filter { $0.isASCII && $0.isNumber })) { error in
                call.send(event, [.string(error)])
            }
        }
        return libraries
    }
}

private final class CancelResetAccountLoomStore {
    private let context: any AccountContextProtocol
    private let phone: String
    private let hash: String
    private var data: CancelAccountResetData
    private let nextDisposable = MetaDisposable()
    private let cancelDisposable = MetaDisposable()
    private var update: ((Value) -> Void)?

    init(context: any AccountContextProtocol, phone: String, data: CancelAccountResetData) {
        self.context = context
        self.phone = phone
        self.hash = data.hash
        self.data = data
    }

    deinit {
        nextDisposable.dispose()
        cancelDisposable.dispose()
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        self.update = update
        start(data)
        return { [weak self] in
            self?.update = nil
            self?.stop()
        }
    }

    func cancel(_ code: String, _ completion: @escaping (String) -> Void) {
        let signal = context.engine.auth.requestCancelAccountReset(phoneCodeHash: hash, phoneCode: code) |> deliverOnMainQueue
        cancelDisposable.set(showModalProgress(signal: signal, for: context.window).start(error: { error in
            switch error {
            case .generic:
                completion("generic")
            case .invalidCode:
                completion("invalidCode")
            case .codeExpired:
                completion("expired")
            case .limitExceeded:
                completion("limitExceeded")
            }
        }, completed: {
            completion("")
        }))
    }

    private func stop() {
        nextDisposable.set(nil)
        cancelDisposable.set(nil)
    }

    private func start(_ data: CancelAccountResetData) {
        self.data = data
        publish()
    }

    func requestNext() {
        nextDisposable.set((context.engine.auth.requestNextCancelAccountResetOption(phoneNumber: phone, phoneCodeHash: data.hash) |> deliverOnMainQueue).start(next: { [weak self] next in
            self?.start(next)
        }))
    }

    private func publish() {
        var length = 0
        var type = "other"
        switch data.type {
        case let .sms(value):
            length = Int(value)
            type = "sms"
        case let .call(value):
            length = Int(value)
            type = "call"
        case let .otherSession(value):
            length = Int(value)
            type = "otherSession"
        default:
            break
        }
        var next = ""
        if let nextType = data.nextType {
            switch nextType {
            case .sms:
                next = "sms"
            case .call:
                next = "call"
            default:
                next = "other"
            }
        }
        var timeout = -1
        var countdownStart = 0.0
        if data.nextType != nil, let value = data.timeout {
            timeout = Int(max(0, value))
            countdownStart = Date().timeIntervalSince1970
        }
        update?(.record(["length": .int(length), "type": .string(type), "next": .string(next), "timeout": .int(timeout), "countdownStart": .double(countdownStart)]))
    }
}
