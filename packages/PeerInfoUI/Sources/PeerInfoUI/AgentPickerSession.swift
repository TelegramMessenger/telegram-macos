import Foundation
import SwiftSignalKit
import TelegramCore

final class AgentPickerSession {
    enum Mode: String {
        case model
        case effort
    }

    enum Choice: Equatable {
        case model(String)
        case effort(EngineAgentEffort)
    }

    struct State: Equatable {
        var configuration: AgentConfiguration
        var active = true
        var ready = false
        var searchInput = ""
        var query = ""
        var models: [EngineAgentModel] = []
        var nextOffset: String?
        var loading = false
        var catalogError: AgentServiceError?
        var draft: Choice?
        var saving = false
        var saveError: AgentServiceError?

        var selectedModelId: String? {
            if case let .model(id) = draft { return id }
            return configuration.modelId
        }

        var selectedEffort: EngineAgentEffort? {
            guard configuration.effortSupported else { return nil }
            if case let .effort(effort) = draft { return effort }
            return configuration.displayEffort
        }

        var canSave: Bool {
            guard active, ready, !saving, let draft else { return false }
            switch draft {
            case let .model(id):
                return id != configuration.modelId
            case let .effort(effort):
                return configuration.displayEffort.map { $0 != effort } ?? false
            }
        }
    }

    let mode: Mode
    private let service: any AgentService
    private let debounce: Double
    private let statePromise: ValuePromise<State>
    private let settings = MetaDisposable()
    private let request = MetaDisposable()
    private(set) var state: State {
        didSet { statePromise.set(state) }
    }
    private var requestId = 0
    private var failedOffset: String?
    private var consumedOffsets = Set<String>()

    var updates: Signal<State, NoError> { statePromise.get() }

    init(service: any AgentService, mode: Mode, configuration: AgentConfiguration, debounce: Double = 0.3) {
        self.service = service
        self.mode = mode
        self.debounce = debounce
        let state = State(configuration: configuration, loading: mode == .model)
        self.state = state
        self.statePromise = ValuePromise(state, ignoreRepeated: true)
        settings.set((service.state |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.apply(state)
        }))
    }

    deinit {
        settings.dispose()
        request.dispose()
    }

    func search(_ input: String) {
        guard state.active, mode == .model, input != state.searchInput else { return }
        var next = state
        next.searchInput = input
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query != state.query else {
            state = next
            return
        }
        requestId += 1
        request.set(nil)
        consumedOffsets.removeAll()
        next.query = query
        next.models = []
        next.nextOffset = nil
        next.catalogError = nil
        next.loading = true
        state = next
        if state.ready {
            load(offset: nil, delayed: !query.isEmpty)
        }
    }

    func loadMore() {
        guard state.active, state.ready, !state.loading, state.catalogError == nil, let offset = state.nextOffset else { return }
        load(offset: offset)
    }

    func retry() {
        guard state.active, state.ready, !state.loading, state.catalogError != nil else { return }
        load(offset: failedOffset)
    }

    func chooseModel(_ id: String) {
        guard state.active, state.ready, mode == .model, state.models.contains(where: { $0.id == id }) else { return }
        stage(.model(id))
    }

    func chooseEffort(_ effort: EngineAgentEffort) {
        guard state.active, state.ready, mode == .effort, state.configuration.effortSupported else { return }
        stage(.effort(effort))
    }

    private func stage(_ choice: Choice) {
        var next = state
        next.draft = choice
        next.saveError = nil
        if !next.saving && !next.canSave {
            next.draft = nil
        }
        state = next
    }

    func save() {
        guard state.canSave, let choice = state.draft else { return }
        let before = state.configuration
        let signal: Signal<AgentConfiguration?, AgentServiceError>
        switch choice {
        case let .model(id):
            signal = service.setModel(id)
        case let .effort(effort):
            signal = service.setEffort(effort)
        }
        var next = state
        next.saving = true
        next.saveError = nil
        state = next
        _ = (signal |> deliverOnMainQueue).startStandalone(next: { [weak self] configuration in
            self?.finishSave(choice, before: before, configuration: configuration)
        }, error: { [weak self] error in
            self?.failSave(choice, error: error)
        })
    }

    private func finishSave(_ choice: Choice, before: AgentConfiguration, configuration: AgentConfiguration?) {
        guard state.active else { return }
        guard let configuration, configuration.providerId == before.providerId else {
            invalidate()
            return
        }
        var next = state
        if next.configuration == before {
            next.configuration = configuration
        }
        next.saving = false
        if next.draft == choice || !next.canSave {
            next.draft = nil
        }
        state = next
    }

    private func failSave(_ choice: Choice, error: AgentServiceError) {
        guard state.active else { return }
        var next = state
        next.saving = false
        next.saveError = error
        if error == .invalidModel, next.draft == choice {
            next.draft = nil
        }
        state = next
        switch error {
        case .invalidModel:
            consumedOffsets.removeAll()
            var next = state
            next.models = []
            next.nextOffset = nil
            state = next
            load(offset: nil)
        case .missingKey, .invalidKey, .invalidProvider, .invalidEffort:
            service.reload()
        case .unavailable, .generic:
            break
        }
    }

    private func invalidate() {
        requestId += 1
        request.set(nil)
        var next = state
        next.active = false
        next.loading = false
        next.saving = false
        next.draft = nil
        state = next
    }

    private func apply(_ settings: AgentConnectionsState) {
        guard state.active else { return }
        switch settings {
        case .loading, .failed:
            return
        case .unavailable, .loaded:
            break
        }
        guard case let .loaded(connections) = settings, let configuration = connections.configuration,
              configuration.providerId == state.configuration.providerId else {
            invalidate()
            return
        }
        let shouldLoad = !state.ready && mode == .model
        var next = state
        next.configuration = configuration
        next.ready = true
        if !next.saving && !next.canSave {
            next.draft = nil
        }
        state = next
        if shouldLoad {
            load(offset: nil)
        }
    }

    private func load(offset: String?, delayed: Bool = false) {
        requestId += 1
        let id = requestId
        var next = state
        next.loading = true
        next.catalogError = nil
        state = next
        let service = self.service
        let providerId = state.configuration.providerId
        let query = state.query.isEmpty ? nil : state.query
        let start: Signal<Void, AgentServiceError> = .single(())
        let kickoff = delayed && debounce > 0 ? start |> delay(debounce, queue: .mainQueue()) : start
        request.set((kickoff
        |> mapToSignal { service.models(providerId: providerId, query: query, offset: offset) }
        |> deliverOnMainQueue).start(next: { [weak self] page in
            guard let self, self.requestId == id else { return }
            if let offset {
                self.consumedOffsets.insert(offset)
            }
            var next = self.state
            var seen = Set(next.models.map(\.id))
            next.models.append(contentsOf: page.models.filter { seen.insert($0.id).inserted })
            next.nextOffset = page.nextOffset.flatMap { self.consumedOffsets.contains($0) ? nil : $0 }
            next.loading = false
            self.state = next
        }, error: { [weak self] error in
            guard let self, self.requestId == id else { return }
            self.failedOffset = offset
            var next = self.state
            next.catalogError = error
            next.loading = false
            self.state = next
        }))
    }

}
