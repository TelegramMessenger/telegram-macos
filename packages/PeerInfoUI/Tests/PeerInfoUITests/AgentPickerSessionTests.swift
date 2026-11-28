import Foundation
import XCTest
import SwiftSignalKit
import TelegramCore
@testable import PeerInfoUI

final class AgentPickerSessionTests: XCTestCase {
    func testSearchCancelsPriorQueryAndPaginatesWithOpaqueCursor() {
        let service = TestAgentService()
        let picker = AgentPickerSession(service: service, mode: .model, configuration: service.configuration, debounce: 0)
        var state: AgentPickerSession.State?
        let subscription = picker.updates.start(next: { state = $0 })
        defer { subscription.dispose() }

        XCTAssertEqual(service.catalog.map(\.query), [nil])
        picker.search("   vendor  ")
        XCTAssertTrue(service.catalog[0].cancelled)
        XCTAssertEqual(service.catalog.map(\.query), [nil, "vendor"])
        XCTAssertEqual(state?.searchInput, "   vendor  ")
        picker.search("   vendor ")
        XCTAssertEqual(state?.searchInput, "   vendor ")
        XCTAssertEqual(service.catalog.map(\.query), [nil, "vendor"])
        service.catalog[0].answer(.init(models: [model("stale")], nextOffset: "stale"))
        XCTAssertTrue(state?.models.isEmpty == true)

        service.catalog[1].answer(.init(models: [model("vendor/first"), model("vendor/first")], nextOffset: "opaque/+=="))
        XCTAssertEqual(state?.models.map(\.id), ["vendor/first"])
        picker.loadMore()
        picker.loadMore()
        XCTAssertEqual(service.catalog.count, 3)
        XCTAssertEqual(service.catalog[2].provider, "openrouter")
        XCTAssertEqual(service.catalog[2].query, "vendor")
        XCTAssertEqual(service.catalog[2].offset, "opaque/+==")
        XCTAssertTrue(state?.loading == true)
        XCTAssertEqual(state?.nextOffset, "opaque/+==")

        service.catalog[2].fail(.generic)
        XCTAssertEqual(state?.models.map(\.id), ["vendor/first"])
        XCTAssertEqual(state?.catalogError, .generic)
        XCTAssertEqual(state?.nextOffset, "opaque/+==")
        picker.retry()
        XCTAssertTrue(state?.loading == true)
        XCTAssertEqual(state?.nextOffset, "opaque/+==")
        XCTAssertEqual(service.catalog[3].offset, "opaque/+==")
        service.catalog[3].answer(.init(models: [model("vendor/first"), model("vendor/second")], nextOffset: "opaque/+=="))
        XCTAssertEqual(state?.models.map(\.id), ["vendor/first", "vendor/second"])
        XCTAssertNil(state?.nextOffset)
        picker.loadMore()
        XCTAssertEqual(service.catalog.count, 4)

        picker.search("  ")
        XCTAssertNil(service.catalog[4].query)
        XCTAssertNil(service.catalog[4].offset)
        service.catalog[4].answer(.init(models: [], nextOffset: nil))
        XCTAssertFalse(state?.loading ?? true)
        XCTAssertTrue(state?.models.isEmpty == true)
    }

    func testModelSaveUsesFullIDAndWaitsForConfirmedSettings() {
        let service = TestAgentService()
        let picker = AgentPickerSession(service: service, mode: .model, configuration: service.configuration, debounce: 0)
        var state: AgentPickerSession.State?
        let subscription = picker.updates.start(next: { state = $0 })
        defer { subscription.dispose() }

        let reasoner = model("vendor/reasoner:free")
        service.catalog[0].answer(.init(models: [reasoner], nextOffset: nil))
        picker.chooseModel("unknown")
        XCTAssertTrue(service.modelWrites.isEmpty)
        picker.chooseModel(reasoner.id)
        XCTAssertEqual(state?.selectedModelId, reasoner.id)
        XCTAssertTrue(state?.canSave == true)
        XCTAssertTrue(service.modelWrites.isEmpty)
        picker.save()
        picker.save()
        XCTAssertEqual(service.modelWrites, ["vendor/reasoner:free"])
        XCTAssertTrue(state?.saving == true)
        XCTAssertEqual(state?.configuration.modelId, "vendor/original")

        service.finishMutation(.invalidModel)
        XCTAssertEqual(state?.saveError, .invalidModel)
        XCTAssertEqual(state?.configuration.modelId, "vendor/original")
        XCTAssertEqual(service.catalog.count, 2)
        service.catalog[1].answer(.init(models: [reasoner], nextOffset: nil))
        picker.chooseModel(reasoner.id)
        picker.save()
        service.publish(provider: "openrouter", model: reasoner.id, effort: .expert, supported: true)
        service.finishMutation(nil)
        XCTAssertEqual(state?.configuration.modelId, reasoner.id)
        XCTAssertEqual(state?.configuration.displayEffort, .expert)
        XCTAssertNil(state?.saveError)
        XCTAssertFalse(state?.saving ?? true)
        picker.chooseModel(reasoner.id)
        picker.save()
        XCTAssertEqual(service.modelWrites.count, 2)
    }

    func testEffortAvailabilityDefaultAndRemoteUpdates() {
        let service = TestAgentService()
        let picker = AgentPickerSession(service: service, mode: .effort, configuration: service.configuration, debounce: 0)
        var state: AgentPickerSession.State?
        let subscription = picker.updates.start(next: { state = $0 })
        defer { subscription.dispose() }
        XCTAssertEqual(EngineAgentEffort.allCases.map(\.rawValue), ["fast", "medium", "expert", "ultra"])
        XCTAssertEqual(state?.configuration.displayEffort, .medium)
        XCTAssertTrue(service.catalog.isEmpty)
        picker.chooseEffort(.medium)
        XCTAssertTrue(service.effortWrites.isEmpty)
        picker.chooseEffort(.ultra)
        XCTAssertTrue(service.effortWrites.isEmpty)
        picker.save()
        picker.chooseEffort(.expert)
        picker.save()
        XCTAssertEqual(state?.selectedEffort, .expert)
        XCTAssertEqual(service.effortWrites, [.ultra])
        service.finishMutation(.invalidEffort)
        XCTAssertEqual(service.reloads, 1)
        XCTAssertEqual(state?.configuration.displayEffort, .medium)

        service.publish(provider: "openrouter", model: "vendor/basic", effort: .expert, supported: false)
        XCTAssertNil(state?.configuration.displayEffort)
        picker.chooseEffort(.fast)
        XCTAssertEqual(service.effortWrites, [.ultra])
        service.publish(provider: "openrouter", model: "vendor/advanced", effort: .expert, supported: true)
        XCTAssertEqual(state?.configuration.displayEffort, .expert)
        picker.chooseEffort(.fast)
        picker.save()
        service.publish(provider: "openrouter", model: "vendor/advanced", effort: .fast, supported: true)
        service.finishMutation(nil)
        XCTAssertEqual(state?.configuration.displayEffort, .fast)
    }

    func testDraftRemainsEditableDuringSaveAndSurvivesRetry() {
        let service = TestAgentService()
        let picker = AgentPickerSession(service: service, mode: .effort, configuration: service.configuration)
        XCTAssertFalse(picker.state.canSave)
        picker.chooseEffort(.fast)
        XCTAssertTrue(picker.state.canSave)
        XCTAssertTrue(service.effortWrites.isEmpty)
        picker.chooseEffort(.medium)
        XCTAssertFalse(picker.state.canSave)

        picker.chooseEffort(.ultra)
        picker.save()
        picker.chooseEffort(.expert)
        XCTAssertEqual(picker.state.selectedEffort, .expert)
        XCTAssertFalse(picker.state.canSave)
        XCTAssertEqual(service.effortWrites, [.ultra])
        service.publish(provider: "openrouter", model: "vendor/original", effort: .ultra, supported: true)
        service.finishMutation(nil)
        XCTAssertEqual(picker.state.configuration.displayEffort, .ultra)
        XCTAssertEqual(picker.state.selectedEffort, .expert)
        XCTAssertTrue(picker.state.canSave)

        picker.save()
        service.finishMutation(.generic)
        XCTAssertEqual(picker.state.saveError, .generic)
        XCTAssertEqual(picker.state.selectedEffort, .expert)
        XCTAssertTrue(picker.state.canSave)
        picker.save()
        XCTAssertEqual(service.effortWrites, [.ultra, .expert, .expert])
        service.publish(provider: "openrouter", model: "vendor/original", effort: .expert, supported: true)
        service.finishMutation(nil)
        XCTAssertNil(picker.state.draft)
        XCTAssertNil(picker.state.saveError)
        XCTAssertFalse(picker.state.canSave)
    }

    func testProviderSwitchInvalidatesOpenPickerAndCancelsCatalog() {
        let service = TestAgentService()
        let picker = AgentPickerSession(service: service, mode: .model, configuration: service.configuration, debounce: 0)
        var state: AgentPickerSession.State?
        let subscription = picker.updates.start(next: { state = $0 })
        defer { subscription.dispose() }

        service.catalog[0].answer(.init(models: [model("vendor/first")], nextOffset: "next"))
        picker.loadMore()
        service.publish(provider: "openai", model: "default", effort: .medium, supported: false)
        XCTAssertFalse(state?.active ?? true)
        XCTAssertTrue(service.catalog[1].cancelled)
        picker.chooseModel("vendor/first")
        picker.search("vendor")
        XCTAssertTrue(service.modelWrites.isEmpty)
        XCTAssertEqual(service.catalog.count, 2)

        service.publish(provider: "openrouter", model: "vendor/default", effort: .medium, supported: true)
        XCTAssertFalse(state?.active ?? true)
        let reopened = AgentPickerSession(service: service, mode: .model, configuration: service.configuration, debounce: 0)
        withExtendedLifetime(reopened) {
            XCTAssertEqual(service.catalog.count, 3)
            XCTAssertNil(service.catalog.last?.offset)
        }
    }

    func testSingleConnectedProviderCanBeActivatedWhenNoneIsSelected() {
        let provider = AgentProvider(id: "openrouter", name: "Provider", vendor: "", keyUrl: nil, modelsSearchable: true)
        let connection = AgentConnection(id: provider.id, provider: provider)
        XCTAssertTrue(AgentConnections(items: [connection], selectedId: nil).canSelectProvider)
        XCTAssertFalse(AgentConnections(items: [connection], selectedId: connection.id).canSelectProvider)
        XCTAssertFalse(AgentConnections(items: [], selectedId: nil).canSelectProvider)
    }

    private func model(_ id: String) -> EngineAgentModel {
        .init(id: id, name: id, description: nil, iconEmojiId: nil, effortSupported: true)
    }
}

private final class TestAgentService: AgentService {
    final class CatalogRequest {
        let provider: String
        let query: String?
        let offset: String?
        let subscriber: Subscriber<EngineAgentModelsPage, AgentServiceError>
        var cancelled = false

        init(provider: String, query: String?, offset: String?, subscriber: Subscriber<EngineAgentModelsPage, AgentServiceError>) {
            self.provider = provider
            self.query = query
            self.offset = offset
            self.subscriber = subscriber
        }

        func answer(_ page: EngineAgentModelsPage) {
            subscriber.putNext(page)
            subscriber.putCompletion()
        }

        func fail(_ error: AgentServiceError) {
            subscriber.putError(error)
        }
    }

    private let promise = ValuePromise<AgentConnectionsState>(.loading)
    private(set) var configuration = AgentConfiguration(providerId: "openrouter", modelId: "vendor/original", modelName: "Original", effort: nil, effortSupported: true)
    var state: Signal<AgentConnectionsState, NoError> { promise.get() }
    var catalog: [CatalogRequest] = []
    var modelWrites: [String] = []
    var effortWrites: [EngineAgentEffort] = []
    var reloads = 0
    private var mutation: Subscriber<AgentConfiguration?, AgentServiceError>?

    init() {
        update()
    }

    func publish(provider: String, model: String, effort: EngineAgentEffort?, supported: Bool) {
        configuration = .init(providerId: provider, modelId: model, modelName: model, effort: effort, effortSupported: supported)
        update()
    }

    private func update() {
        let provider = AgentProvider(id: configuration.providerId, name: "Provider", vendor: "", keyUrl: nil, modelsSearchable: true)
        let connection = AgentConnection(id: provider.id, provider: provider)
        promise.set(.loaded(.init(items: [connection], selectedId: provider.id, providers: [provider], configuration: configuration)))
    }

    func models(providerId: String, query: String?, offset: String?) -> Signal<EngineAgentModelsPage, AgentServiceError> {
        return Signal { subscriber in
            let request = CatalogRequest(provider: providerId, query: query, offset: offset, subscriber: subscriber)
            self.catalog.append(request)
            return ActionDisposable { request.cancelled = true }
        }
    }

    func setModel(_ id: String) -> Signal<AgentConfiguration?, AgentServiceError> {
        return Signal { subscriber in
            self.modelWrites.append(id)
            self.mutation = subscriber
            return EmptyDisposable
        }
    }

    func setEffort(_ effort: EngineAgentEffort) -> Signal<AgentConfiguration?, AgentServiceError> {
        return Signal { subscriber in
            self.effortWrites.append(effort)
            self.mutation = subscriber
            return EmptyDisposable
        }
    }

    func finishMutation(_ error: AgentServiceError?) {
        let current = mutation
        mutation = nil
        if let error {
            current?.putError(error)
        } else {
            current?.putNext(configuration)
            current?.putCompletion()
        }
    }

    func reload() { reloads += 1 }
    func providers() -> Signal<[AgentProvider], AgentServiceError> { .single([]) }
    func connect(provider: AgentProvider, apiKey: String) -> Signal<AgentConnection, AgentServiceError> { .fail(.generic) }
    func select(connectionId: String) -> Signal<Never, AgentServiceError> { .complete() }
    func remove(connectionId: String) -> Signal<Never, AgentServiceError> { .complete() }
}
