import XCTest
@testable import HarnessCore

final class ItemIdsTests: XCTestCase {
    private struct Store {
        let name: String
        let open: (URL) -> (create: () throws -> Int, remove: (Int) -> Void)
    }

    private let stores: [Store] = [
        Store(name: "loops") { url in
            let loops = ChatLoops(url: url, journal: Journal(url: nil), dispatch: { _ in }, run: { _, _ in .success("") }, deliver: { _, _ in })
            return ({ try loops.start(chat: "42", agent: nil, session: "s-\(UUID().uuidString)", prompt: "check the build", interval: 3600).get().id }, { _ = loops.stop(chat: "42", id: $0) })
        },
        Store(name: "automations") { url in
            let automations = Automations(url: url, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
            return ({ try automations.schedule(title: "Report", prompt: "send the report", at: nil, inMinutes: 60, everyMinutes: 0, reportTo: "42").get().id }, { _ = automations.remove(id: $0) })
        },
        Store(name: "hooks") { url in
            let hooks = AppHooks(url: url, journal: Journal(url: nil))
            return ({ try hooks.create(event: "before_send", instructions: "Fix grammar", title: nil, agent: nil, chats: nil).get().id }, { _ = hooks.remove(id: $0) })
        },
        Store(name: "timers") { url in
            let timers = ChatTimers(url: url, journal: Journal(url: nil), deliver: { _ in true })
            return ({ try timers.set(seconds: 3600, message: "ring", chat: "42").get().id }, { _ = timers.cancel(id: $0, chat: nil) })
        },
        Store(name: "missions") { url in
            let missions = Missions(url: url, journal: Journal(url: nil))
            return ({ try missions.create(title: "Book", goal: "book a table", kind: nil, chat: "42").get().id }, { _ = missions.remove($0) })
        },
        Store(name: "agents") { url in
            let agents = CustomAgents(url: url, journal: Journal(url: nil))
            return ({ try agents.create(name: "Agent \(UUID().uuidString.prefix(6))", instructions: "review code").get().id }, { _ = agents.remove(id: $0) })
        }
    ]

    func testARemovedItemsIdIsNeverGivenToANewOne() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ids-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for store in stores {
            let url = root.appendingPathComponent("\(store.name).json")
            let first = store.open(url)
            let kept = try first.create()
            let removed = try first.create()
            first.remove(removed)
            let next = try first.create()
            XCTAssertNotEqual(next, removed, "\(store.name): work still running for the removed item must not find the new one")
            first.remove(next)
            let reopened = store.open(url)
            let afterRestart = try reopened.create()
            XCTAssertFalse([kept, removed, next].contains(afterRestart), "\(store.name): ids stay unique after a restart")
            XCTAssertGreaterThan(afterRestart, next, store.name)
        }
    }

    func testIdsContinueAfterTheExistingOnes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ids-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for store in stores {
            let url = root.appendingPathComponent("\(store.name).json")
            let first = store.open(url)
            let a = try first.create()
            let b = try first.create()
            try FileManager.default.removeItem(at: url.deletingPathExtension().appendingPathExtension("last-id"))
            let reopened = store.open(url)
            XCTAssertEqual(try reopened.create(), max(a, b) + 1, "\(store.name): a file from before the counter keeps counting from its items")
        }
    }
}
