import Foundation
import IsolatedServiceProbes

public enum IsolatedHelperFolder {
    public static func make(_ programs: [String: String], files data: [URL] = [], isPrepared: Bool = false) throws -> URL {
        let files = FileManager.default, build = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let folder = files.temporaryDirectory.appendingPathComponent("isolated-helper-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in data { try files.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent)) }
        #if os(Windows)
        for (name, program) in programs { try files.copyItem(at: build.appendingPathComponent(program + ".exe"), to: folder.appendingPathComponent(name + ".exe")) }
        let search = (ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "PATH" }?.value ?? "").split(separator: ";").map { URL(fileURLWithPath: String($0)) }
        let runtime = search.first { files.fileExists(atPath: $0.appendingPathComponent("swiftCore.dll").path) }
        for source in [build, runtime].compactMap({ $0 }) {
            for name in try files.contentsOfDirectory(atPath: source.path) where name.lowercased().hasSuffix(".dll") {
                try files.copyItem(at: source.appendingPathComponent(name), to: folder.appendingPathComponent(name))
            }
        }
        let path = folder.path.replacingOccurrences(of: "/", with: "\\")
        for (item, rights) in [(path + "\\*.dll", "(RX)")] + (isPrepared ? [(path, "(RA,S)")] : []) {
            let grant = Process()
            grant.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\icacls.exe")
            grant.arguments = [item, "/grant", "*S-1-15-2-1:" + rights, "/Q"]
            try grant.run()
            grant.waitUntilExit()
        }
        #else
        for (name, program) in programs { try files.copyItem(at: build.appendingPathComponent(program), to: folder.appendingPathComponent(name)) }
        #endif
        return folder
    }

    public static func remove(_ folder: URL) {
        let files = FileManager.default
        #if os(Windows)
        for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".exe") { _ = isolated_probe_end_helper(String(name.dropLast(4))) }
        #endif
        let limit = Date(timeIntervalSinceNow: 5)
        while files.fileExists(atPath: folder.path), (try? files.removeItem(at: folder)) == nil, Date() < limit { Thread.sleep(forTimeInterval: 0.05) }
    }
}
