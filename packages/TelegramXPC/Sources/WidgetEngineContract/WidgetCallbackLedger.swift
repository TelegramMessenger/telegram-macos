package struct WidgetCallbackLedger {
    private enum Exchange: Hashable {
        case query, request, morph(Int), evaluation(Int)
    }

    private var open: Set<Exchange> = []
    private var callbacks = 0, queries = 0, requests = 0, gesture = 0, taps = 0
    private var isEngine = false, mayAct = false, mayAsk = false, mayAskInBackground = false, mayUseWallet = false, needsTap = true

    package init() {}

    package mutating func accept(_ input: WidgetEngineInput) -> Bool {
        switch input {
        case .open(.engine, _): isEngine = true
        case let .message(.start(_, configuration)):
            mayAct = !configuration.isPreview
            mayAsk = mayAct && configuration.canQuery
            mayAskInBackground = mayAsk && configuration.canQueryInBackground
            mayUseWallet = mayAsk && configuration.hasWallet
            needsTap = configuration.isStrict
        case let .message(.activationEvent(_, gesture)) where gesture > self.gesture:
            self.gesture = gesture
            taps += 1
        case let .answer(query, _): return query == queries && open.remove(.query) != nil
        case let .message(.answer(request, _, _, _)): return request == requests && open.remove(.request) != nil
        case let .call(id, .morph): return open.insert(.morph(id)).inserted
        case let .call(id, .evaluate): return open.insert(.evaluation(id)).inserted
        default: break
        }
        return true
    }

    package mutating func accept(_ batch: WidgetCallbackBatch) -> Bool {
        guard batch.first == callbacks + 1 else { return false }
        callbacks += batch.callbacks.count
        return batch.callbacks.allSatisfy { accept($0) }
    }

    private mutating func accept(_ callback: WidgetEngineCallback) -> Bool {
        switch callback {
        case .died: return true
        case _ where !isEngine: return false
        case let .query(id, _):
            queries += 1
            return id == queries && open.insert(.query).inserted
        case let .request(id, _, wallet): return openRequest(id) && (wallet ? mayUseWallet : mayAsk) && (mayAskInBackground && !wallet || spendTap())
        case let .wallet(id, _, _, _, _, _): return openRequest(id) && mayUseWallet && (gesture > 0 || !needsTap)
        case .bridge(.openLink, _), .bridge(.openTelegramLink, _), .copyText: return mayAct && spendTap()
        case .bridge(.haptic, _), .storage: return mayAct
        case let .morphed(call, _): return open.remove(.morph(call)) != nil
        case let .evaluated(call, _): return open.remove(.evaluation(call)) != nil
        case .signal, .message, .ops, .binaryOps, .log, .diagnostic, .bridge(.ready, _), .stats: return true
        }
    }

    private mutating func openRequest(_ id: Int) -> Bool {
        requests += 1
        return id == requests && open.insert(.request).inserted
    }

    private mutating func spendTap() -> Bool {
        taps -= needsTap ? 1 : 0
        return taps >= 0
    }
}
