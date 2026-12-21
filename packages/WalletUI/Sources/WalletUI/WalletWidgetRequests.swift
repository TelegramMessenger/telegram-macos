import Foundation
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import WalletContext
import WidgetSandbox
import InputDataUI

@available(macOS 10.15, *)
public func widgetWalletAvailable(_ context: any AccountContextProtocol) -> Bool {
    WalletUIHooks.shared?.walletContext(context) != nil && WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable
}

@available(macOS 10.15, *)
public func openWidgetWallet(context: any AccountContextProtocol, message: Message, call: WidgetSandbox.WalletCall, complete: @escaping (Result<WidgetSandbox.WidgetRequestAnswer, WidgetSandbox.WidgetRequestFailure>) -> Void) {
    let bot: TelegramUser?
    if let id = message.inlineBotAttribute?.peerId {
        bot = message.peers[id] as? TelegramUser
    } else if let author = message.forwardInfo?.author as? TelegramUser, author.botInfo != nil {
        bot = author
    } else {
        bot = message.author as? TelegramUser
    }
    guard let bot else { complete(.failure(.notAllowed)); return }
    let messageId = message.id
    openWidgetWallet(context: context, bot: bot, call: call, queryAnswer: { queryType, data in
        context.engine.messages.requestBotWidgetQueryAnswer(messageId: messageId, data: data, queryType: queryType)
    }, complete: complete)
}

@available(macOS 10.15, *)
public func openProfileWidgetWallet(context: any AccountContextProtocol, bot: TelegramUser, call: WidgetSandbox.WalletCall, complete: @escaping (Result<WidgetSandbox.WidgetRequestAnswer, WidgetSandbox.WidgetRequestFailure>) -> Void) {
    let botId = bot.id
    openWidgetWallet(context: context, bot: bot, call: call, queryAnswer: { queryType, data in
        context.engine.peers.requestBotProfileWidgetQueryAnswer(botId: botId, data: data, queryType: queryType)
    }, complete: complete)
}

@available(macOS 10.15, *)
private func openWidgetWallet(context: any AccountContextProtocol, bot: TelegramUser, call: WidgetSandbox.WalletCall, queryAnswer: @escaping (BotWidgetQueryType, Data) -> Signal<Data?, BotWidgetQueryError>, complete: @escaping (Result<WidgetSandbox.WidgetRequestAnswer, WidgetSandbox.WidgetRequestFailure>) -> Void) {
    guard widgetWalletAvailable(context), let hooks = WalletUIHooks.shared, let wallet = hooks.walletContext(context) else { complete(.failure(.notAllowed)); return }
    guard bot.botInfo != nil else { complete(.failure(.notAllowed)); return }
    let environment = hooks.makeEnvironment(context)
    let hasSigningWallet: Bool
    if case let .wallet(info) = wallet.stateValue.phase { hasSigningWallet = info.canSign } else { hasSigningWallet = false }
    if !hasSigningWallet {
        guard let setup = WalletController(context: context, environment: environment, walletContext: wallet) else {
            complete(.failure(.failed))
            return
        }
        let waiting = MetaDisposable()
        let demand = wallet.beginWalletScreenUpdates()
        var resuming = false
        let closed = setup.onDeinit
        setup.onDeinit = {
            closed?()
            waiting.dispose()
            demand.dispose()
            if !resuming { complete(.failure(.rejected)) }
        }
        waiting.set((wallet.state |> deliverOnMainQueue |> filter { state in
            if case let .wallet(info) = state.phase { return info.canSign }
            return false
        } |> take(1)).start(next: { [weak setup] _ in
            resuming = true
            setup?.close()
            openWidgetWallet(context: context, bot: bot, call: call, queryAnswer: queryAnswer, complete: complete)
        }))
        LoomScreens.present(setup, for: context.window)
        return
    }
    if case .sendTransaction = call, case let .wallet(info) = wallet.stateValue.phase, wallet.stateValue.balance.currentValue == 0 {
        let waiting = MetaDisposable()
        let demand = wallet.beginWalletScreenUpdates()
        var resuming = false
        guard let receive = LoomScreens.controller("wallet.receive", context: context, state: ["address": .string(info.address)], native: ["environment": environment, "wallet": wallet], onClose: {
            waiting.dispose()
            demand.dispose()
            if !resuming { complete(.failure(.rejected)) }
        }) as? LoomScreenModal else {
            waiting.dispose()
            demand.dispose()
            complete(.failure(.rejected))
            return
        }
        waiting.set((wallet.state |> deliverOnMainQueue |> filter { ($0.balance.currentValue ?? 0) > 0 } |> take(1)).start(next: { [weak receive] _ in
            resuming = true
            receive?.close()
            openWidgetWallet(context: context, bot: bot, call: call, queryAnswer: queryAnswer, complete: complete)
        }))
        LoomScreens.present(receive, for: context.window)
        return
    }
    let payload: [String: Any]
    switch call {
    case let .sendTransaction(transaction, _): payload = transaction.json
    case let .signData(signature, _): payload = signature.json
    }
    guard let json = try? JSONSerialization.data(withJSONObject: payload), let json = String(data: json, encoding: .utf8) else { complete(.failure(.badRequest)); return }
    let operations = DisposableSet()
    let demand = wallet.beginWalletScreenUpdates()
    operations.add(demand)
    var finished = false
    var approved = false
    var prepared: WidgetWalletPreparedCall?
    let finish: (Result<WidgetSandbox.WidgetRequestAnswer, WidgetSandbox.WidgetRequestFailure>) -> Void = { result in
        guard !finished else { return }
        finished = true
        if let prepared { wallet.discardWidgetWalletCall(prepared) }
        complete(result)
        operations.dispose()
    }
    operations.add((wallet.prepareWidgetWalletCall(method: call.method, json: json, botId: bot.id.id._internalGetInt64Value(), botName: environment.peerTitle(bot, compact: false), botUsername: bot.addressName)
    |> deliverOnMainQueue).start(next: { value in
        prepared = value
        guard let result = WalletTonConnectController(context: context, environment: environment, walletContext: wallet, subject: .operation(value.presentation), requestingBot: bot, inputDelay: 0.75, approve: { approvedUI in
            approved = true
            operations.add((wallet.completeWidgetWalletCall(value) |> deliverOnMainQueue).start(next: { queryType in
                operations.add((queryAnswer(queryType, Data(call.data.utf8)) |> deliverOnMainQueue).start(next: { answer in
                    finish(.success(WidgetSandbox.WidgetRequestAnswer(result: answer.flatMap { String(data: $0, encoding: .utf8) })))
                }, error: { error in
                    switch error {
                    case .timeout: finish(.failure(.timeout))
                    case .rateLimited: finish(.failure(.rateLimited))
                    case .failed: finish(.failure(.failed))
                    }
                }))
                approvedUI(.success(()))
            }, error: { error in
                finish(.failure(walletWidgetRequestFailure(error)))
                approvedUI(.success(()))
            }))
        }, cancelled: {
            if !approved { finish(.failure(.rejected)) }
        }, closed: {
            if !approved { finish(.failure(.rejected)) }
        }) else {
            finish(.failure(.failed))
            return
        }
        LoomScreens.present(result.0, for: context.window)
    }, error: { error in
        finish(.failure(walletWidgetRequestFailure(error)))
    }))
}

@available(macOS 10.15, *)
func walletWidgetRequestFailure(_ error: WalletContext.WalletError) -> WidgetSandbox.WidgetRequestFailure {
    switch error {
    case .authorizationCancelled: return .rejected
    case .network: return .failed
    default: return .badRequest
    }
}
