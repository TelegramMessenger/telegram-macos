import Foundation

public struct DictatorRunner {
    public var transport: DictatorTransport
    public var print: (String) -> Void
    public var printError: (String) -> Void
    public var readInput: () -> String
    public var environment: [String: String]
    public var launch: (Int) -> Bool
    public var serveMCP: () -> Void
    public var executable: String

    public init(transport: DictatorTransport, print: @escaping (String) -> Void, printError: @escaping (String) -> Void, readInput: @escaping () -> String, environment: [String: String], launch: @escaping (Int) -> Bool, serveMCP: @escaping () -> Void, executable: String) {
        self.transport = transport
        self.print = print
        self.printError = printError
        self.readInput = readInput
        self.environment = environment
        self.launch = launch
        self.serveMCP = serveMCP
        self.executable = executable
    }

    public func run(_ arguments: [String]) -> Int32 {
        let command: DictatorCommand
        switch DictatorCLI.parse(arguments) {
        case let .failure(error):
            printError("error: \(error.message)")
            return 2
        case let .success(parsed):
            command = parsed
        }
        switch command {
        case .help:
            print(DictatorCLI.usage)
            return 0
        case .guide:
            print(DictatorGuide.text(executable: executable))
            return 0
        case .mcp:
            serveMCP()
            return 0
        case let .launch(timeout):
            if launch(timeout) {
                print("Dictator is running.")
                return 0
            }
            printError("error: Dictator didn't answer within \(timeout) s")
            return 3
        case let .status(json):
            return request("GET", "/v1/status", body: nil) { body in
                json ? DictatorRunner.pretty(body) : DictatorCLI.statusText(body)
            }
        case let .doctor(json):
            return request("GET", "/v1/setup", body: nil) { body in
                json ? DictatorRunner.pretty(body) : DictatorCLI.doctorText(body)
            }
        case let .setup(call):
            var key: String?
            switch call.apiKey {
            case .standardInput:
                key = readInput().trimmingCharacters(in: .whitespacesAndNewlines)
            case let .environment(name):
                key = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines)
            case nil:
                break
            }
            if call.apiKey != nil, key?.isEmpty != false {
                printError("error: no API key was given")
                return 2
            }
            return request("POST", call.path, body: call.body(key: key)) { DictatorRunner.pretty($0) }
        }
    }

    func request(_ method: String, _ path: String, body: [String: Any]?, render: ([String: Any]) -> String) -> Int32 {
        do {
            let response = try transport.send(method: method, path: path, json: body)
            guard (200 ..< 300).contains(response.status) else {
                printError("error: \(DictatorCLI.refusalHint(response))")
                return DictatorCLI.exitCode(status: response.status)
            }
            print(render(response.json))
            return 0
        } catch let error as DictatorClientError {
            printError("error: \(error.message)")
            if case .notRunning = error {
                return 3
            }
            return 1
        } catch {
            printError("error: \(error)")
            return 1
        }
    }

    static func pretty(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    public static func waitForDictator(_ transport: DictatorTransport, timeout: Int, open: () -> Bool) -> Bool {
        if (try? transport.send(method: "GET", path: "/v1/status", json: nil))?.status == 200 {
            return true
        }
        guard open() else {
            return false
        }
        let deadline = Date().addingTimeInterval(TimeInterval(timeout))
        while Date() < deadline {
            if (try? transport.send(method: "GET", path: "/v1/status", json: nil))?.status == 200 {
                return true
            }
            usleep(500_000)
        }
        return false
    }

    public static func openDictator(executable: URL?) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if let app = DictatorCLI.appBundle(executable: executable) {
            process.arguments = ["-g", app.path]
        } else {
            process.arguments = ["-g", "-b", "org.telegram.agent-harness"]
        }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
