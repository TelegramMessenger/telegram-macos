#if canImport(AppKit)
import AppKit
#endif
import Foundation
import LoomApp
@_spi(LoomPluginTools) import LoomPlugins
import LoomStore
import LoomCompiler
import LoomCompilerXPC
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import LoomWidgets
import XCTest
@testable import AssistantStudio

enum StudioLabEnvironment {
    static func installFixtureMetadata() {
        LoomPluginMetadata.installDeveloperFixtureParser { data in
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LoomPluginError.invalid("Expected a fixture manifest") }
            return object
        }
    }
}

enum StudioCaptureSupport {
    static let hasSoftwareSnapshot: Bool = {
        guard let document = try? LoomCompiler.compile("Text(\"x\")", libraries: LoomWidgetProfile.libraries, trust: .untrusted) else { return false }
        let view = LoomPlatformView.withSoftwareSnapshot {
            LoomWidgetSession.makeView(document: document, state: [:], theme: .light, locale: "en", frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        }
        return LoomPlatformView.withSoftwareSnapshot { view.snapshotPNG(scale: 1) } != nil
    }()
}

func studioTestProjects(root: URL, trashIn trashRoot: URL) -> LoomDeveloperProjects {
    LoomDeveloperProjects(root: root, metadata: StudioPluginMetadata()) { url in
        let folder = trashRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }
}

final class ScriptedUser {
    enum InstallAnswer {
        case acceptAll
        case accept(Set<String>)
        case decline
    }

    var installs: [InstallAnswer] = []
    var confirms: [Bool] = []
    var grants: [Bool] = []
    private(set) var sheets: [(heading: String, detail: String, permissions: [String])] = []
    private(set) var confirmations: [String] = []
    private(set) var grantPrompts: [String] = []
    private(set) var writeProposals: [TelegramWriteProposal] = []

    func answerInstall(heading: String, detail: String, permissions: [String]) -> InstallAnswer {
        sheets.append((heading, detail, permissions))
        return installs.isEmpty ? .acceptAll : installs.removeFirst()
    }
    func answerConfirm(_ title: String) -> Bool { confirmations.append(title); return confirms.isEmpty ? true : confirms.removeFirst() }
    func answerGrant(_ prompt: String) -> Bool { grantPrompts.append(prompt); return grants.isEmpty ? true : grants.removeFirst() }
    func answerWrite(_ proposal: TelegramWriteProposal) -> Bool { writeProposals.append(proposal); return false }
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
    private(set) var reopened = 0

    init(runtime: LoomPluginRuntime, user: ScriptedUser) {
        self.runtime = runtime
        self.user = user
        runtime.requestPermission = { [weak user] record, grant, completion in
            completion(user?.answerGrant("Allow \(record.manifest.name) to use \(grant)?") ?? false)
        }
        runtime.confirmWrite = { [weak user] proposal, authority, completion in
            guard let user, user.answerWrite(proposal) else { completion(nil); return }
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
            case .decline: completion(.failure(LoomPluginError.denied("The user declined"))); return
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

    func requestGrant(plugin id: String, grant: String, completion: @escaping (Bool) -> Void) { runtime.requestGrant(id, grant: grant, completion: completion) }
    func confirm(title: String, text: String, action: String, completion: @escaping (Bool) -> Void) { completion(user.answerConfirm(title)) }
    func studioDidChange() {}

    @discardableResult
    func present(_ item: LoomPluginContribution, context: LoomPluginContext, locale: Locale = .current) -> LoomView? {
        guard let session = try? runtime.open(item, context: context),
              let view = LoomPlatformView.withSoftwareSnapshot({ session.makeView(theme: .light, locale: locale, frame: CGRect(x: 0, y: 0, width: 360, height: 480)) }) else { return nil }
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
        let result: [String: Any]
    }

    let studio: AssistantStudio
    let catalog: Catalog
    var rules: [String: String] = [:]
    var maxSteps = 40
    private(set) var turns: [Turn] = []
    private(set) var answer: String?

    init(studio: AssistantStudio, catalog: Catalog) {
        self.studio = studio
        self.catalog = catalog
    }

    var calls: [String] { turns.map(\.name) }
    var last: [String: Any] { turns.last?.result ?? [:] }
    func result(_ name: String, _ index: Int = -1) -> [String: Any] {
        let matching = turns.filter { $0.name == name }
        return matching.isEmpty ? [:] : matching[index < 0 ? matching.count + index : index].result
    }
    func perform(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
        guard let spec = catalog.tools[name] else { return ["ok": false, "error": "unknown tool \(name)"] }
        let parameters = spec["parameters"] as? [String: Any] ?? [:]
        if let missing = (spec["required"] as? [String] ?? []).first(where: { arguments[$0] == nil }) { return ["ok": false, "error": "missing required argument \(missing)"] }
        if let unknown = arguments.keys.first(where: { parameters[$0] == nil }) { return ["ok": false, "error": "unknown argument \(unknown)"] }
        if (rules[name] ?? spec["rule"] as? String) == "deny" { return ["ok": false, "error": "the user doesn't allow this in Dictator (\(spec["title"] ?? name))"] }
        var reply: [String: Any]?
        studio.call(name, arguments.merging(["_reads": true]) { original, _ in original }) { reply = $0 }
        let deadline = Date(timeIntervalSinceNow: 10)
        while reply == nil, Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        return reply ?? ["ok": false, "error": "no reply"]
    }
    @discardableResult
    func run(_ request: String, _ script: (Agent) -> Step?) -> String {
        for _ in 0..<maxSteps {
            guard let step = script(self) else { break }
            switch step {
            case let .call(name, arguments): turns.append(Turn(name: name, result: perform(name, arguments)))
            case let .reply(text): answer = text; return text
            }
        }
        answer = answer ?? "I stopped: the step budget for this request ran out before the work was done."
        return answer!
    }
}

final class Script {
    private var steps: [(Agent) -> Agent.Step?]
    private var index = 0
    init(_ steps: [(Agent) -> Agent.Step?]) { self.steps = steps }
    func next(_ agent: Agent) -> Agent.Step? {
        while index < steps.count { defer { index += 1 }; if let value = steps[index](agent) { return value } }
        return nil
    }
}

func call(_ name: String, _ arguments: [String: Any] = [:]) -> (Agent) -> Agent.Step? { { _ in .call(name, arguments) } }
func reply(_ text: String) -> (Agent) -> Agent.Step? { { _ in .reply(text) } }
func when(_ condition: @escaping (Agent) -> Bool, _ step: @escaping (Agent) -> Agent.Step?) -> (Agent) -> Agent.Step? { { condition($0) ? step($0) : nil } }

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
        fixtureBackend = StudioFixtureBackend()
        writeEngine = TelegramMockEngine(preset: .standard)
        writeEngine.peerTitles = [StudioFixtureBackend.workChat: "Design Team", "peer:2:43": "Backend", StudioFixtureBackend.friendChat: "Anna", StudioFixtureBackend.familyChat: "Mom", "peer:2:50": "Rust News"]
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
        studio = nil; agent = nil; writeEngine = nil
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func ok(_ result: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result["ok"] as? Bool, true, "\(result["error"] ?? result)", file: file, line: line)
    }

    func texts(_ result: [String: Any]) -> [String] { result["texts"] as? [String] ?? [] }

    func png(_ result: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        guard let path = result["png"] as? String else { XCTFail("no capture in \(result)", file: file, line: line); return }
        #if canImport(AppKit)
        guard let image = NSImage(contentsOfFile: path) else { XCTFail("no capture in \(result)", file: file, line: line); return }
        XCTAssertGreaterThan(image.size.width, 50, file: file, line: line)
        #else
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), data.count >= 24,
              data.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else { XCTFail("no capture in \(result)", file: file, line: line); return }
        let width = data[16..<20].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        XCTAssertGreaterThan(width, 50, file: file, line: line)
        #endif
        XCTAssertGreaterThan((result["bytes"] as? Int) ?? 1000, 500, file: file, line: line)
    }

    func waitUntil(_ timeout: TimeInterval = 2, _ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        return condition()
    }
}
