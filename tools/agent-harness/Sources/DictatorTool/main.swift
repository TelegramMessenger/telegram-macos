import DictatorSetup
import Foundation

signal(SIGPIPE, SIG_IGN)
let executableURL = Bundle.main.executableURL
let transport = DictatorSocket(timeout: 600)
let executable = DictatorCLI.mcpExecutablePath(executable: executableURL)
let launch: (Int) -> Bool = { timeout in
    DictatorRunner.waitForDictator(transport, timeout: timeout) {
        DictatorRunner.openDictator(executable: executableURL)
    }
}
let runner = DictatorRunner(
    transport: transport,
    print: { Swift.print($0) },
    printError: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) },
    readInput: { String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self) },
    environment: ProcessInfo.processInfo.environment,
    launch: launch,
    serveMCP: {
        let server = DictatorMCPServer(transport: transport, guide: DictatorGuide.text(executable: executable), version: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1", launch: launch)
        server.serve(input: FileHandle.standardInput, output: FileHandle.standardOutput)
    },
    executable: executable
)
exit(runner.run(Array(CommandLine.arguments.dropFirst())))
