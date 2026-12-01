import XCTest
@testable import HarnessCore

final class TaskBridgeTests: XCTestCase {
    private var listenFd: Int32 = -1
    private var port: UInt16 = 0
    private var proxy: ProxyServer!
    private var agents: CustomAgents!
    private var scriptURL: URL!

    override func setUpWithError() throws {
        agents = CustomAgents(url: nil, journal: Journal(url: nil))
        _ = try agents.create(name: "Researcher", instructions: "Find facts about hotels and prices. Cite sources.").get()
        _ = try agents.create(name: "Writer", instructions: "Write short, friendly messages.").get()
        proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil, agents: agents)
        listenFd = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(listenFd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(listenFd, 8), 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listenFd, $0, &length) }
        }
        port = UInt16(bigEndian: address.sin_port)
        let fd = listenFd
        let proxy = proxy!
        Thread.detachNewThread {
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { return }
                proxy.accept(fd: client)
            }
        }
        scriptURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness_mcp_tasks_\(getpid()).py")
        try GuestFiles.harnessMCP.write(to: scriptURL, atomically: true, encoding: .utf8)
    }

    override func tearDown() {
        close(listenFd)
        try? FileManager.default.removeItem(at: scriptURL)
    }

    private func runServer(_ messages: [[String: Any]], arguments: [String]) throws -> [[String: Any]] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", scriptURL.path, "tasks"] + arguments
        process.environment = ["HARNESS_URL": "http://127.0.0.1:\(port)/harness/"]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        var payload = Data()
        for message in messages {
            payload.append(try JSONSerialization.data(withJSONObject: message))
            payload.append(Data("\n".utf8))
        }
        input.fileHandleForWriting.write(payload)
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }

    private func text(_ reply: [String: Any]?) -> String {
        let result = reply?["result"] as? [String: Any]
        return (result?["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
    }

    func testAnAskedAgentCanUseTheTaskToolsWhileItsAskerWaits() throws {
        let listed = DispatchSemaphore(value: 0)
        var answeredInTime = false
        agents.converse = { _, _, _, _ in
            answeredInTime = listed.wait(timeout: .now() + 6) == .success
            return .success(answeredInTime ? "I checked the team first: 120 EUR." : "I never got the team list.")
        }
        let replies = try runServerSignalling(listed, [
            ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "ask_agent", "arguments": ["agent": "Researcher", "message": "What does Hotel Lisboa cost?", "from": "Writer"]]],
            ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "list_agents", "arguments": [:]]]
        ])
        XCTAssertEqual(replies.compactMap { $0["id"] as? Int }, [2, 1], "the asked agent's own call is answered while the ask is still running")
        XCTAssertTrue(answeredInTime)
        XCTAssertTrue(text(replies.first { $0["id"] as? Int == 1 }).contains("120 EUR"))
        XCTAssertTrue(text(replies.first { $0["id"] as? Int == 2 }).contains("Researcher"))
    }

    private func runServerSignalling(_ semaphore: DispatchSemaphore, _ messages: [[String: Any]]) throws -> [[String: Any]] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", scriptURL.path, "tasks"] + ToolCatalog.tasks.serverArguments
        process.environment = ["HARNESS_URL": "http://127.0.0.1:\(port)/harness/"]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        var payload = Data()
        for message in messages {
            payload.append(try JSONSerialization.data(withJSONObject: message))
            payload.append(Data("\n".utf8))
        }
        input.fileHandleForWriting.write(payload)
        var collected = Data()
        var replies: [[String: Any]] = []
        let deadline = Date().addingTimeInterval(20)
        while replies.count < messages.count, Date() < deadline {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty {
                break
            }
            collected.append(chunk)
            replies = String(decoding: collected, as: UTF8.self).split(separator: "\n").compactMap {
                try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
            }
            if replies.contains(where: { $0["id"] as? Int == 2 }) {
                semaphore.signal()
            }
        }
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        return replies
    }

    func testTheTaskBridgeRunsAsksBesideEachOtherButKeepsWritesInOrder() {
        let arguments = ToolCatalog.tasks.serverArguments
        let parallel = Set((arguments.first { $0.hasPrefix("parallel=") } ?? "").dropFirst("parallel=".count).split(separator: ",").map(String.init))
        XCTAssertTrue(parallel.isSuperset(of: ["ask_agent", "ask_agents", "delegate_to_agent", "list_agents"]))
        for name in parallel {
            XCTAssertTrue(ToolCatalog.tasks.names.contains(name), "\(name) is not a task tool")
        }
        for write in ["create_agent", "update_agent", "remove_agent", "schedule_task", "watch_chat", "set_timer", "create_hook", "create_group", "remove_group", "start_background_task"] {
            XCTAssertFalse(parallel.contains(write), "\(write) changes state, so two of them in one turn keep their order")
        }
        XCTAssertTrue(arguments.contains("wait=\(ToolCatalog.tasks.serialWait)"))
        XCTAssertTrue(GuestScripts.bootstrap(config: .default, agentAPIKey: "k").contains("mcp_servers.tasks.supports_parallel_tool_calls true"))
    }

    func testALateCallOutsideTelegramDoesNotBlameTelegram() throws {
        agents.converse = { _, _, _, _ in
            Thread.sleep(forTimeInterval: 1)
            return .success("ok")
        }
        let replies = try runServer([
            ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "ask_agent", "arguments": ["agent": "Researcher", "message": "price?", "from": "Writer"]]],
            ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "create_agent", "arguments": ["name": "Late", "instructions": "Arrive after everyone else has finished."]]]
        ], arguments: ["parallel=list_agents", "wait=0.3"])
        XCTAssertTrue(text(replies.first { $0["id"] as? Int == 1 }).contains("ok"))
        let late = text(replies.first { $0["id"] as? Int == 2 })
        XCTAssertTrue(late.hasPrefix("Not run: it waited too long behind the call before it."), late)
        XCTAssertNil(agents.find("Late"))
    }
}
