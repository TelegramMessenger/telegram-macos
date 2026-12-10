import AssistantStudioLab
import AppKit
import Foundation
import LoomCore
import LoomPlugins
import LoomStore
import LoomCompiler
import LoomCompilerXPC
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AssistantStudio

final class ScriptedUser {
    enum InstallAnswer {
        case acceptAll
        case accept(Set<String>)
        case decline
    }

    var installs: [InstallAnswer] = []
    var confirms: [Bool] = []
    var grants: [Bool] = []
    var writeApprovals: [Bool] = []
    private(set) var sheets: [(heading: String, detail: String, permissions: [String])] = []
    private(set) var confirmations: [String] = []
    private(set) var grantPrompts: [String] = []
    private(set) var writeProposals: [TelegramWriteProposal] = []

    func answerInstall(heading: String, detail: String, permissions: [String]) -> InstallAnswer {
        sheets.append((heading, detail, permissions))
        return installs.isEmpty ? .acceptAll : installs.removeFirst()
    }

    func answerConfirm(_ title: String) -> Bool {
        confirmations.append(title)
        return confirms.isEmpty ? true : confirms.removeFirst()
    }

    func answerGrant(_ prompt: String) -> Bool {
        grantPrompts.append(prompt)
        return grants.isEmpty ? true : grants.removeFirst()
    }

    func answerWrite(_ proposal: TelegramWriteProposal) -> Bool {
        writeProposals.append(proposal)
        return writeApprovals.isEmpty ? false : writeApprovals.removeFirst()
    }
}

final class TestPresenter: AssistantStudioPresenter {
    struct Panel {
        let item: LoomPluginContribution
        let context: LoomPluginContext
        var session: LoomPluginSession
        var view: LoomView
    }

    let runtime: LoomPluginRuntime
    let user: ScriptedUser
    private(set) var panels: [Panel] = []
    private(set) var changes = 0
    private(set) var reopened = 0

    init(runtime: LoomPluginRuntime, user: ScriptedUser) {
        self.runtime = runtime
        self.user = user
        runtime.requestPermission = { [weak user] record, grant, completion in
            completion(user?.answerGrant("Allow \(record.manifest.name) to use \(grant)?") ?? false)
        }
        runtime.confirmWrite = { [weak user] proposal, authority, completion in
            guard let user, user.answerWrite(proposal) else {
                completion(nil)
                return
            }
            completion(proposal.approve(hostAuthority: authority))
        }
    }

    func install(_ plan: LoomPluginInstall, attribution: String, completion: @escaping (Result<Set<String>, Error>) -> Void) {
        do {
            let package = plan.package
            let heading = (plan.previous == nil ? "Install " : "Update ") + package.manifest.name + "?"
            let consent: Set<String>
            switch user.answerInstall(heading: heading, detail: attribution, permissions: plan.added.sorted()) {
            case .acceptAll: consent = plan.added
            case let .accept(chosen): consent = chosen.intersection(plan.added)
            case .decline:
                completion(.failure(LoomPluginError.denied("The user declined")))
                return
            }
            let reopen = panels.filter { $0.item.pluginID == package.manifest.id }
            try runtime.registry.install(plan, consent: consent)
            panels.removeAll { $0.item.pluginID == package.manifest.id }
            for panel in reopen {
                if let item = runtime.contributions(panel.context).first(where: { $0.entryID == panel.item.entryID }), present(item, context: panel.context) != nil {
                    reopened += 1
                }
            }
            completion(.success(consent))
        } catch {
            completion(.failure(error))
        }
    }

    func requestGrant(plugin id: String, grant: String, completion: @escaping (Bool) -> Void) {
        runtime.requestGrant(id, grant: grant, completion: completion)
    }

    func confirm(title: String, text: String, action: String, completion: @escaping (Bool) -> Void) {
        completion(user.answerConfirm(title))
    }

    func studioDidChange() {
        changes += 1
    }

    @discardableResult
    func present(_ item: LoomPluginContribution, context: LoomPluginContext, locale: Locale = .current) -> LoomView? {
        guard let session = try? runtime.open(item, context: context),
              let view = LoomView.withSoftwareSnapshot({ session.makeView(theme: .light, locale: locale, frame: CGRect(x: 0, y: 0, width: 360, height: 480)) }) else { return nil }
        view.updateNow()
        panels.append(Panel(item: item, context: context, session: session, view: view))
        return view
    }

    @discardableResult
    func open(_ pluginID: String, entry entryID: String? = nil, locale: Locale = .current) -> LoomView? {
        guard let record = runtime.registry.record(pluginID),
              let entry = record.manifest.extensions.first(where: { entryID == nil ? !$0.point.background : $0.id == entryID }) else { return nil }
        let context = StudioSandbox.context(for: entry)
        guard let item = runtime.contributions(context).first(where: { $0.pluginID == pluginID && $0.entryID == entry.id }) else { return nil }
        return present(item, context: context, locale: locale)
    }

    func liveTexts(_ pluginID: String) -> [String] {
        panels.filter { $0.item.pluginID == pluginID && $0.session.active }.flatMap { panel -> [String] in
            panel.view.updateNow()
            return StudioCapture.texts(panel.view)
        }
    }
}

struct Catalog {
    let tools: [String: [String: Any]]
    let groups: [[String: Any]]

    static let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent/Resources/telegram-tools.json").standardizedFileURL

    static func load() throws -> Catalog {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let tools = try XCTUnwrap(object["tools"] as? [[String: Any]])
        return Catalog(tools: Dictionary(uniqueKeysWithValues: tools.compactMap { tool in (tool["name"] as? String).map { ($0, tool) } }),
                       groups: object["groups"] as? [[String: Any]] ?? [])
    }
}

final class Agent {
    enum Step {
        case call(String, [String: Any])
        case reply(String)
    }

    struct Turn {
        let name: String
        let arguments: [String: Any]
        let result: [String: Any]
    }

    let studio: AssistantStudio
    let catalog: Catalog
    var rules: [String: String] = [:]
    var maxSteps = 40
    private(set) var turns: [Turn] = []
    private(set) var answer: String?
    private(set) var request = ""

    init(studio: AssistantStudio, catalog: Catalog) {
        self.studio = studio
        self.catalog = catalog
    }

    var calls: [String] { turns.map(\.name) }
    var last: [String: Any] { turns.last?.result ?? [:] }

    func result(_ name: String, _ index: Int = -1) -> [String: Any] {
        let matching = turns.filter { $0.name == name }
        guard !matching.isEmpty else { return [:] }
        return matching[index < 0 ? matching.count + index : index].result
    }

    func perform(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
        guard let spec = catalog.tools[name] else { return ["ok": false, "error": "unknown tool \(name)"] }
        let parameters = spec["parameters"] as? [String: Any] ?? [:]
        for key in spec["required"] as? [String] ?? [] where arguments[key] == nil {
            return ["ok": false, "error": "missing required argument \(key)"]
        }
        if let unknown = arguments.keys.first(where: { parameters[$0] == nil }) {
            return ["ok": false, "error": "unknown argument \(unknown)"]
        }
        if (rules[name] ?? spec["rule"] as? String) == "deny" {
            return ["ok": false, "error": "the user doesn't allow this in Dictator (\(spec["title"] ?? name))"]
        }
        var reply: [String: Any]?
        studio.call(name, arguments.merging(["_reads": true]) { original, _ in original }) { reply = $0 }
        let deadline = Date(timeIntervalSinceNow: 10)
        while reply == nil, Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        return reply ?? ["ok": false, "error": "no reply"]
    }

    @discardableResult
    func run(_ request: String, _ script: (Agent) -> Step?) -> String {
        self.request = request
        for _ in 0..<maxSteps {
            guard let step = script(self) else { break }
            switch step {
            case let .call(name, arguments):
                turns.append(Turn(name: name, arguments: arguments, result: perform(name, arguments)))
            case let .reply(text):
                answer = text
                return text
            }
        }
        answer = answer ?? "I stopped: the step budget for this request ran out before the work was done."
        return answer!
    }
}

final class Script {
    private var steps: [(Agent) -> Agent.Step?]
    private var index = 0

    init(_ steps: [(Agent) -> Agent.Step?]) {
        self.steps = steps
    }

    func next(_ agent: Agent) -> Agent.Step? {
        while index < steps.count {
            let step = steps[index]
            index += 1
            if let value = step(agent) { return value }
        }
        return nil
    }
}

func call(_ name: String, _ arguments: [String: Any] = [:]) -> (Agent) -> Agent.Step? {
    { _ in .call(name, arguments) }
}

func reply(_ text: String) -> (Agent) -> Agent.Step? {
    { _ in .reply(text) }
}

func when(_ condition: @escaping (Agent) -> Bool, _ step: @escaping (Agent) -> Agent.Step?) -> (Agent) -> Agent.Step? {
    { agent in condition(agent) ? step(agent) : nil }
}

class StudioTestCase: XCTestCase {
    var requiresTrustedInstall: Bool { false }
    var root: URL!
    var store: LoomStore!
    var registry: LoomPluginRegistry!
    var runtime: LoomPluginRuntime!
    var fixtureBackend: StudioFixtureBackend!
    var writeEngine: TelegramMockEngine!
    var user: ScriptedUser!
    var presenter: TestPresenter!
    var studio: AssistantStudio!
    var agent: Agent!

    override func setUpWithError() throws {
        StudioLabEnvironment.installFixtureMetadata()
        LoomCompilation.useInProcessCompiler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("assistant-studio-tests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = LoomStore(backend: LoomStoreMemoryBackend())
        let store = self.store!
        registry = try LoomPluginRegistry(root: root.appendingPathComponent("plugins"), store: { store }, requireTrustedInstall: requiresTrustedInstall)
        let backend = StudioFixtureBackend()
        self.fixtureBackend = backend
        let writeEngine = TelegramMockEngine(preset: .standard)
        writeEngine.peerTitles[StudioFixtureBackend.workChat] = "Design Team"
        writeEngine.peerTitles[StudioFixtureBackend.backendChat] = "Backend"
        writeEngine.peerTitles[StudioFixtureBackend.friendChat] = "Anna"
        writeEngine.peerTitles[StudioFixtureBackend.familyChat] = "Mom"
        writeEngine.peerTitles[StudioFixtureBackend.newsChannel] = "Rust News"
        self.writeEngine = writeEngine
        runtime = LoomPluginRuntime(registry: registry, backend: { [weak self] in self?.fixtureBackend }, writeBackend: { [weak self] in self?.writeEngine }, isPeerVisible: { _ in true })
        user = ScriptedUser()
        presenter = TestPresenter(runtime: runtime, user: user)
        studio = AssistantStudio(environment: AssistantStudioEnvironment(
            root: root.appendingPathComponent("studio"), renderDirectory: root.appendingPathComponent("renders"),
            registry: { [weak self] in self?.registry }, runtime: { [weak self] in self?.runtime },
            compile: LoomPluginPackage.compileInProcess, presenter: presenter))
        agent = Agent(studio: studio, catalog: try Catalog.load())
    }

    override func tearDownWithError() throws {
        for panel in presenter?.panels ?? [] { panel.session.cancel() }
        studio = nil
        agent = nil
        writeEngine = nil
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func ok(_ result: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result["ok"] as? Bool, true, "\(result["error"] ?? result)", file: file, line: line)
    }

    func texts(_ result: [String: Any]) -> [String] {
        result["texts"] as? [String] ?? []
    }

    func png(_ result: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        guard let path = result["png"] as? String, let image = NSImage(contentsOfFile: path) else {
            XCTFail("no capture in \(result)", file: file, line: line)
            return
        }
        XCTAssertGreaterThan(image.size.width, 50, file: file, line: line)
        XCTAssertGreaterThan((result["bytes"] as? Int) ?? 1000, 500, file: file, line: line)
    }

    func waitUntil(_ timeout: TimeInterval = 2, _ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return condition()
    }

    func assertPlainUserText(_ answer: String, file: StaticString = #filePath, line: UInt = #line) {
        let lowered = answer.lowercased()
        let forbidden = [
            "loom", ".loom", ".loomb", "plugin", "плагин", "manifest", "манифест",
            "extension point", "точка расширения", "documents/", "assistant.",
            "mock.json", "test.loom", "networkallowlist", "addon_", "xpc", "bytecode", "байткод"
        ]
        for word in forbidden {
            XCTAssertFalse(lowered.contains(word), "user-facing text leaks internal name \"\(word)\": \(answer)", file: file, line: line)
        }
    }
}
