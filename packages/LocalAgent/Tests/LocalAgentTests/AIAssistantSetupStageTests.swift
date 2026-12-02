import XCTest
import SwiftSignalKit
@testable import LocalAgent

final class AIAssistantSetupStageTests: LocalAgentTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func connected(_ phase: LocalAgentStatus.Phase, detail: String = "", progress: Double? = nil, ready: Bool = false, paired: Bool = true, pairingRequested: Bool = false, hasKey: Bool = true) -> AIAssistantConnection {
        return .connected(LocalAgentStatus(phase: phase, detail: detail, progress: progress, ready: ready, paired: paired, pairingRequested: pairingRequested, hasKey: hasKey))
    }

    private func stage(_ connection: AIAssistantConnection, after seconds: TimeInterval = 60) -> AIAssistantSetupStage? {
        return AIAssistantSetupStage.from(connection, since: start, now: start.addingTimeInterval(seconds))
    }

    func testAReadyAgentShowsNoPanel() {
        XCTAssertNil(stage(connected(.ready, ready: true)))
    }

    func testAssistantTabReplacesContactsOnlyWhileEnabledAndRunning() {
        XCTAssertFalse(AIAssistantService.showsAssistantTab(enabled: false, connection: connected(.ready, ready: true)))
        XCTAssertFalse(AIAssistantService.showsAssistantTab(enabled: true, connection: .notRunning))
        XCTAssertTrue(AIAssistantService.showsAssistantTab(enabled: true, connection: connected(.ready, ready: true)))
        XCTAssertTrue(AIAssistantService.showsAssistantTab(enabled: true, connection: .unreachable("timed out")))
    }

    func testEachSetupPhaseHasItsOwnStage() {
        XCTAssertEqual(stage(.notRunning)?.kind, .notRunning)
        XCTAssertEqual(stage(.unreachable("timed out"))?.kind, .unreachable)
        XCTAssertEqual(stage(connected(.ready, ready: true, paired: false))?.kind, .notConnected)
        XCTAssertEqual(stage(connected(.ready, ready: true, paired: false))?.action, .connect)
        XCTAssertEqual(stage(connected(.stopped, paired: false, pairingRequested: true))?.kind, .waitingForApproval)
        XCTAssertEqual(stage(connected(.ready, ready: true, hasKey: false))?.kind, .chooseModel)
        XCTAssertEqual(stage(connected(.ready, ready: true, hasKey: false))?.action, .openHarness(section: "model"))
        XCTAssertEqual(stage(connected(.notProvisioned))?.kind, .needsSetup)
        XCTAssertEqual(stage(connected(.provisioning))?.kind, .settingUp)
        XCTAssertEqual(stage(connected(.installingPlugin, detail: "Installing GitHub"))?.title, "Installing GitHub")
        XCTAssertEqual(stage(connected(.starting))?.kind, .starting)
        XCTAssertEqual(stage(connected(.ready, ready: false))?.kind, .starting, "ready without a live link is still starting")
        XCTAssertEqual(stage(connected(.stopped))?.kind, .stopped)
        XCTAssertEqual(stage(connected(.failed, detail: "The VM disk is full"))?.text, "The VM disk is full")
    }

    func testAnEndedSignInAsksToSignInAgainInsteadOfChoosingAModel() {
        let ended = AIAssistantConnection.connected(LocalAgentStatus(["phase": "stopped", "paired": true, "hasKey": false, "signInEnded": true, "provider": "chatgpt"]))
        XCTAssertEqual(stage(ended)?.kind, .signInAgain)
        XCTAssertEqual(stage(ended)?.title, "Sign in to ChatGPT again")
        XCTAssertEqual(stage(ended)?.action, .openHarness(section: "model"))
        XCTAssertNotNil(stage(ended, after: 0), "it shows right away")
        let older = AIAssistantConnection.connected(LocalAgentStatus(["phase": "stopped", "paired": true, "hasKey": false, "provider": "chatgpt"]))
        XCTAssertEqual(stage(older)?.kind, .chooseModel, "an older Dictator sends no reason")
        let fine = AIAssistantConnection.connected(LocalAgentStatus(["phase": "ready", "ready": true, "paired": true, "hasKey": true, "signInEnded": true]))
        XCTAssertNil(stage(fine), "a working model wins over a stale flag")
    }

    func testSetupShowsTheGuestStepAndItsProgress() {
        let setup = stage(connected(.provisioning, detail: "Installing packages", progress: 0.42))
        XCTAssertEqual(setup?.text, "Installing packages\u{2026}")
        XCTAssertEqual(setup?.progress, 0.42)
        XCTAssertNil(stage(connected(.provisioning))?.progress)
        XCTAssertEqual(LocalAgentStatus(["phase": "provisioning", "progress": 1.7]).progress, 1, "progress is clamped")
        XCTAssertNil(LocalAgentStatus(["phase": "provisioning"]).progress, "older Dictator sends no progress")
    }

    func testBriefStatesWaitForTheGracePeriod() {
        for connection in [connected(.starting), .unreachable("x"), .notRunning, connected(.installingPlugin)] {
            XCTAssertNil(stage(connection, after: 3), "\(connection)")
            XCTAssertNotNil(stage(connection, after: AIAssistantSetupStage.grace + 1), "\(connection)")
        }
        XCTAssertNotNil(stage(connected(.provisioning), after: 0), "setup shows right away")
        XCTAssertNotNil(stage(connected(.ready, ready: true, hasKey: false), after: 0))
    }

    func testTheServiceTimesTheGraceFromWhenTheStateBegan() {
        let defaults = UserDefaults(suiteName: "setup-stage-\(UUID().uuidString)")!
        let service = AIAssistantService(defaults: defaults)
        service.noteSetup(connected(.starting, detail: "Booting the VM"), now: start)
        XCTAssertNil(service.currentSetupStage)
        service.noteSetup(connected(.starting, detail: "Restarting the agent"), now: start.addingTimeInterval(6))
        XCTAssertNil(service.currentSetupStage, "a new detail within the same state keeps the clock")
        service.noteSetup(connected(.starting, detail: "Restarting the agent"), now: start.addingTimeInterval(12))
        XCTAssertEqual(service.currentSetupStage?.kind, .starting)
        service.noteSetup(connected(.ready, ready: true), now: start.addingTimeInterval(13))
        XCTAssertNil(service.currentSetupStage)
        service.noteSetup(connected(.starting), now: start.addingTimeInterval(14))
        XCTAssertNil(service.currentSetupStage, "the clock restarts after the agent was ready")
    }

    func testALocalModelThatIsDownGetsItsOwnStageAfterTheGrace() {
        let down = LocalAgentStatus(phase: .ready, ready: true, paired: true, hasKey: true, localModel: LocalAgentModelHealth(reachable: false, kind: "notRunning", provider: "LM Studio", problem: "LM Studio isn't running at http://127.0.0.1:1235/v1. Start it and try again."))
        XCTAssertNil(stage(.connected(down), after: 3), "a short blip doesn't flash the panel")
        let running = stage(.connected(down))
        XCTAssertEqual(running?.kind, .modelNotRunning)
        XCTAssertEqual(running?.title, "LM Studio isn\u{2019}t running")
        XCTAssertEqual(running?.text, "LM Studio isn't running at http://127.0.0.1:1235/v1. Start it and try again.")
        XCTAssertEqual(running?.action, .openHarness(section: "model"))

        let moved = LocalAgentStatus(phase: .ready, ready: true, paired: true, hasKey: true, localModel: LocalAgentModelHealth(reachable: false, kind: "otherAddress", provider: "LM Studio", problem: "LM Studio is answering at http://127.0.0.1:1234/v1, not :1235."))
        XCTAssertEqual(stage(.connected(moved))?.kind, .modelNotRunning)

        let empty = LocalAgentStatus(phase: .ready, ready: true, paired: true, hasKey: true, localModel: LocalAgentModelHealth(reachable: false, kind: "noModel", provider: "Ollama"))
        XCTAssertEqual(stage(.connected(empty))?.kind, .modelNotLoaded)
        XCTAssertEqual(stage(.connected(empty))?.title, "Load a model in Ollama")

        let fine = LocalAgentStatus(phase: .ready, ready: true, paired: true, hasKey: true, localModel: LocalAgentModelHealth(reachable: true, kind: "ok", provider: "LM Studio"))
        XCTAssertNil(stage(.connected(fine)))
    }

    func testTheModelStatusIsReadFromTeleharness() {
        let status = LocalAgentStatus(["phase": "ready", "ready": true, "model": "qwen3", "modelStatus": ["reachable": false, "kind": "noModel", "provider": "LM Studio", "problem": "LM Studio has no models loaded."]])
        XCTAssertEqual(status.model, "qwen3", "the model name keeps its own key")
        XCTAssertEqual(status.localModel, LocalAgentModelHealth(reachable: false, kind: "noModel", provider: "LM Studio", problem: "LM Studio has no models loaded."))
        XCTAssertNil(LocalAgentStatus(["phase": "ready"]).localModel, "older Dictator builds send nothing")
    }

    func testAGatewayIsNotAskedToLoadAModel() {
        let problem = "OpenWebUi doesn\u{2019}t offer deepseek-v4.1-flash-free to this API key. Check the model id in Dictator → Model, or the key\u{2019}s access in OpenWebUi."
        let parsed = LocalAgentStatus(["phase": "ready", "ready": true, "paired": true, "hasKey": true, "modelStatus": ["reachable": false, "kind": "modelMissing", "provider": "OpenWebUi", "problem": problem, "gateway": true]])
        XCTAssertEqual(parsed.localModel?.gateway, true)
        let missing = stage(.connected(parsed))
        XCTAssertEqual(missing?.kind, .modelNotLoaded)
        XCTAssertEqual(missing?.title, "OpenWebUi doesn\u{2019}t offer this model")
        XCTAssertEqual(missing?.text, problem)

        let address = LocalAgentStatus(phase: .ready, ready: true, paired: true, hasKey: true, localModel: LocalAgentModelHealth(reachable: false, kind: "badAddress", provider: "OpenWebUi", problem: "OpenWebUi answered with its web page.", gateway: true))
        XCTAssertEqual(stage(.connected(address))?.title, "Check OpenWebUi\u{2019}s address")

        let none = LocalAgentStatus(phase: .ready, ready: true, paired: true, hasKey: true, localModel: LocalAgentModelHealth(reachable: false, kind: "noModel", provider: "OpenWebUi", gateway: true))
        XCTAssertEqual(stage(.connected(none))?.title, "OpenWebUi lists no models")

        let old = LocalAgentStatus(["phase": "ready", "ready": true, "paired": true, "hasKey": true, "modelStatus": ["reachable": false, "kind": "modelMissing", "provider": "LM Studio"]])
        XCTAssertEqual(stage(.connected(old))?.title, "Load a model in LM Studio", "a Dictator without the gateway flag keeps the local wording")
    }

    func testOneSlowStatusAnswerDoesNotShowTheAssistantOffline() {
        let online = connected(.ready, ready: true)
        XCTAssertEqual(online.settingsText, "Online")
        XCTAssertEqual(AIAssistantService.afterMissedPoll(previous: online, missed: 1, error: "timed out").settingsText, "Online")
        XCTAssertEqual(AIAssistantService.afterMissedPoll(previous: online, missed: AIAssistantService.missedPollLimit - 1, error: "timed out").settingsText, "Online")
        XCTAssertEqual(AIAssistantService.afterMissedPoll(previous: online, missed: AIAssistantService.missedPollLimit, error: "timed out").settingsText, "Offline")
        XCTAssertEqual(AIAssistantService.afterMissedPoll(previous: .notRunning, missed: 1, error: "timed out").settingsText, "Offline", "without a status to keep, a failure shows at once")
    }
}
