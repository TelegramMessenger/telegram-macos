import Foundation
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientTwoStep: LoomAppDataBackend {
    struct Step {
        static let family = "settings.twostep"

        let id: String
        var state: [String: Value] = [:]
        var title = ""
        var replaces = false

        init() { id = Self.family }

        init?(_ request: Value) {
            guard let values = request.asList, (4 ... 6).contains(values.count), let id = values[0].asString, id.hasPrefix(Self.family), let fields = values[1].fields else { return nil }
            (self.id, replaces, title) = (id, values[2].isTruthy, values.count > 4 ? values[4].asString ?? "" : "")
            for (name, value) in fields { state[name] = value }
        }
    }

    let hub = LoomAppDataHub()
    private let credentials: LoomPasswordFlow.Credentials
    private let requests: any LoomPasswordRequests
    private let flow: LoomPasswordFlow
    private var holdsNew = false

    init(_ credentials: LoomPasswordFlow.Credentials, _ requests: any LoomPasswordRequests) {
        (self.credentials, self.requests, flow) = (credentials, requests, LoomPasswordFlow(credentials))
    }

    deinit { if holdsNew { credentials.proposed = "" } }

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void { {} }

    func setting(_ key: String) -> LoomAppSetting? { nil }

    func present(_ native: Any, for call: LoomCall) {}

    func perform(_ request: LoomActionRequest, _ call: LoomCall) { perform(request, call) { ($1.origin as? Screen)?.text($0) ?? "" } }

    func perform(_ request: LoomActionRequest, _ call: LoomCall, secret: (String, LoomCall) -> String) {
        if case .twoStepHoldPassword = request.fields { holdsNew = true }
        flow.perform(request, call, requests, secret)
    }
}

extension ClientPages {
    func openTwoStep(_ requests: any LoomPasswordRequests) { show(ClientTwoStep.Step(), LoomPasswordFlow.Credentials(), requests) }

    private func show(_ step: ClientTwoStep.Step, _ credentials: LoomPasswordFlow.Credentials, _ requests: any LoomPasswordRequests) {
        if step.replaces { leave(ClientTwoStep.Step.family) }
        push(step.id, step.state, title: step.title, focus: ["password", "value", "code"], backend: ClientTwoStep(credentials, requests)) { [weak self] request, _ in
            if let next = ClientTwoStep.Step(request) { self?.show(next, credentials, requests) }
        }
    }
}
