import CryptoKit
import Foundation

public enum MacRuntime: String, CaseIterable {
    case node
    case uv

    public var title: String {
        switch self {
        case .node: return "Node.js"
        case .uv: return "uv"
        }
    }

    public static func providing(_ program: String) -> MacRuntime? {
        switch (program as NSString).lastPathComponent {
        case "node", "npm", "npx", "corepack": return .node
        case "uv", "uvx": return .uv
        default: return nil
        }
    }
}

public final class MacRuntimes {
    public static let shared = MacRuntimes()

    public let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AgentHarness/runtimes", isDirectory: true)

    private let installLock = NSLock()

    public var binDirectories: [String] {
        return MacRuntime.allCases.map { bin($0).path }
    }

    private func bin(_ runtime: MacRuntime) -> URL {
        return root.appendingPathComponent(runtime.rawValue, isDirectory: true).appendingPathComponent("bin", isDirectory: true)
    }

    public func isInstalled(_ runtime: MacRuntime) -> Bool {
        let program = runtime == .node ? "node" : "uv"
        return FileManager.default.isExecutableFile(atPath: bin(runtime).appendingPathComponent(program).path)
    }

    public static func resolves(_ program: String, path: String) -> Bool {
        if program.contains("/") {
            return FileManager.default.isExecutableFile(atPath: program)
        }
        return path.split(separator: ":").contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(program)") }
    }

    public func ensure(_ program: String, path: String, journal: Journal?) throws {
        guard let runtime = MacRuntime.providing(program), !MacRuntimes.resolves(program, path: path) else {
            return
        }
        installLock.lock()
        defer { installLock.unlock() }
        guard !isInstalled(runtime) else {
            return
        }
        journal?.log("mcp", "\(program) isn't on this Mac; installing a private copy of \(runtime.title)")
        do {
            switch runtime {
            case .node: try installNode()
            case .uv: try installUV()
            }
            journal?.log("mcp", "\(runtime.title) installed in \(bin(runtime).path)")
        } catch {
            journal?.log("mcp", "\(runtime.title) install failed: \(error)")
            throw HarnessFailure("\(program) isn't on this Mac and \(runtime.title) couldn't be installed automatically (\(error)). Install it from \(runtime == .node ? "https://nodejs.org" : "https://docs.astral.sh/uv"), then try again.")
        }
    }

    private static var isArm: Bool {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return machine.hasPrefix("arm64")
    }

    private func installNode() throws {
        let base = "https://nodejs.org/dist/latest-v22.x/"
        let sums = String(decoding: try MacRuntimes.download(URL(string: base + "SHASUMS256.txt")!), as: UTF8.self)
        let suffix = "-darwin-\(MacRuntimes.isArm ? "arm64" : "x64").tar.gz"
        guard let line = sums.split(separator: "\n").first(where: { $0.hasSuffix(suffix) }), let name = line.split(separator: " ").last, let sum = line.split(separator: " ").first else {
            throw HarnessFailure("no Node.js build for this Mac")
        }
        let archive = try MacRuntimes.download(URL(string: base + name)!)
        try MacRuntimes.verify(archive, String(sum))
        try unpack(archive, into: .node, stripComponents: 1)
    }

    private func installUV() throws {
        let name = "uv-\(MacRuntimes.isArm ? "aarch64" : "x86_64")-apple-darwin.tar.gz"
        let base = "https://github.com/astral-sh/uv/releases/latest/download/"
        let sum = String(decoding: try MacRuntimes.download(URL(string: base + name + ".sha256")!), as: UTF8.self).split(separator: " ").first.map(String.init) ?? ""
        let archive = try MacRuntimes.download(URL(string: base + name)!)
        try MacRuntimes.verify(archive, sum)
        try unpack(archive, into: .uv, stripComponents: 1, subdirectory: "bin")
    }

    private func unpack(_ archive: Data, into runtime: MacRuntime, stripComponents: Int, subdirectory: String? = nil) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let staging = root.appendingPathComponent(".\(runtime.rawValue)-\(UUID().uuidString)", isDirectory: true)
        let destination = subdirectory.map { staging.appendingPathComponent($0, isDirectory: true) } ?? staging
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        let file = staging.appendingPathComponent("archive.tar.gz")
        try archive.write(to: file)
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", file.path, "-C", destination.path, "--strip-components", "\(stripComponents)"]
        try tar.run()
        tar.waitUntilExit()
        try manager.removeItem(at: file)
        guard tar.terminationStatus == 0 else {
            throw HarnessFailure("couldn't unpack \(runtime.title)")
        }
        let final = root.appendingPathComponent(runtime.rawValue, isDirectory: true)
        try? manager.removeItem(at: final)
        try manager.moveItem(at: staging, to: final)
    }

    private static func verify(_ data: Data, _ expected: String) throws {
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard !expected.isEmpty, actual == expected.lowercased() else {
            throw HarnessFailure("the download didn't match its checksum")
        }
    }

    private static func download(_ url: URL) throws -> Data {
        var result: Result<Data, Error> = .failure(HarnessFailure("no response"))
        let done = DispatchSemaphore(value: 0)
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.setValue("Dictator", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                result = .failure(error)
            } else if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                result = .failure(HarnessFailure("\(url.host ?? "server") answered \(status)"))
            } else {
                result = .success(data ?? Data())
            }
            done.signal()
        }.resume()
        done.wait()
        return try result.get()
    }
}
