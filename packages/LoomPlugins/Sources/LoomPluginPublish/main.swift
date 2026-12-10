import Foundation
import LoomPluginPublishing

let usage = """
    loom-plugin-publish keygen <dir>
    loom-plugin-publish publish --repo <Loom-plugins checkout> --key <private key file> [--secrets <env file>]
    """

func value(_ flag: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
    return arguments[index + 1]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

@available(macOS 10.15, *)
func run(_ arguments: [String]) throws {
    switch arguments.first {
    case "keygen" where arguments.count == 2:
        print(try LoomPluginPublisher.keygen(URL(fileURLWithPath: arguments[1])))
    case "publish":
        guard let repo = value("--repo", in: arguments), let keyPath = value("--key", in: arguments),
              arguments.count == (arguments.contains("--secrets") ? 7 : 5) else { fail(usage) }
        let secrets = try value("--secrets", in: arguments).map { try LoomPluginPublisher.secrets(at: URL(fileURLWithPath: $0)) } ?? [:]
        let publisher = LoomPluginPublisher(repository: URL(fileURLWithPath: repo),
                                            key: try LoomPluginPublisher.privateKey(at: URL(fileURLWithPath: keyPath)), secrets: secrets)
        let report = try publisher.publish()
        for line in report.substitutions {
            print("substituted \(line); the value is now public inside the published package")
        }
        for line in report.unchanged { print("unchanged \(line)") }
        for line in report.warnings { print("warning: \(line)") }
        for line in report.published { print("published \(line)") }
        print(report.indexWritten ? "index written" : "index unchanged", "(\(report.indexEntries.count) entries)")
        for line in report.indexEntries { print("index \(line)") }
    default:
        fail(usage)
    }
}

if #available(macOS 10.15, *) {
    do { try run(Array(CommandLine.arguments.dropFirst())) }
    catch { fail("error: \(error.localizedDescription)") }
} else {
    fail("loom-plugin-publish needs macOS 10.15 or later")
}
