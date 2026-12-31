import Foundation
import LoomAssetCore
import LoomWireBytes
import XCTest
@_spi(LoomPluginTools) import LoomPluginsCore

open class PluginArchiveTestCase: XCTestCase {
    override open func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }
}

extension XCTestCase {
    public func pluginTestDirectory(prefix: String = "") throws -> URL {
        let temporary = FileManager.default.temporaryDirectory
        let directory = prefix.isEmpty
            ? temporary.appendingPathComponent(UUID().uuidString, isDirectory: true)
            : temporary.appendingPathComponent(prefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    @discardableResult public func waitFor(seconds: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        return condition()
    }
}

public func pluginSoundPayload(seconds: Double, rate: Int, channels: Int, seed: Int) -> Data {
    let frames = Int(seconds * Double(rate))
    var samples = [Float](repeating: 0, count: frames * channels)
    for i in 0..<samples.count { samples[i] = Float(sin(Double(i + seed) * 0.01)) * 0.3 }
    var data = Data()
    LoomWireBytes.appendWords([0x3141_4754, 1 | UInt32(channels) << 16, UInt32(rate), UInt32(frames)], to: &data)
    LoomWireBytes.appendWords(samples, to: &data)
    return data
}

public typealias PluginFixtureJSON = [String: Any]

public func pluginFixtureFiles(id: String, name: String, source: String, version: String = "1.0.0",
                        engine: String = "1.0.0", author: String = "Tests", permissions: [PluginFixtureJSON] = [],
                        entries: [PluginFixtureJSON]? = nil, bot: PluginFixtureJSON? = nil,
                        change: (inout PluginFixtureJSON) -> Void = { _ in }) throws -> [String: Data] {
    var manifest: PluginFixtureJSON = [
        "format": 1, "id": id, "name": name, "version": version, "author": author,
        "minimumEngineVersion": engine, "documents": ["main": "documents/main.loom"],
        "permissions": permissions,
        "extensions": entries ?? [["id": "settings", "point": "settings", "document": "main", "title": name]]
    ]
    manifest["bot"] = bot
    change(&manifest)
    return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
            "documents/main.loom": Data(source.utf8)]
}

public func pluginFixturePermissions(_ ids: [String], required: Bool = false, reason: String = "Needed for the test") -> [PluginFixtureJSON] {
    ids.map { ["id": $0, "required": required, "reason": reason] }
}

public func pluginFixturePermissions(_ grants: [String: Bool]) -> [PluginFixtureJSON] {
    grants.sorted { $0.key < $1.key }.map { ["id": $0.key, "required": $0.value, "reason": "Needed for the test"] }
}

open class PluginBotTestCase: XCTestCase {
    public let bot: PluginFixtureJSON = ["username": "terminal_farm_game", "origin": "https://app9248632448.tgcloud.ai", "key": "00112233445566778899aabbccddeeff"]
    public let source = """
    import bot
    state context = [:]
    state answer = nil
    state failure = nil
    on hello() {
        failure = nil
        try { answer = await bot.call("hello", ["x": 1]) } catch err { failure = err }
    }
    Text("Farm")
    """

    public func files(bot: PluginFixtureJSON?, grants: [String] = ["bot.call"], source: String? = nil) throws -> [String: Data] {
        try pluginFixtureFiles(id: "org.example.farm", name: "Farm", source: source ?? self.source, version: "2.7.0",
                               permissions: pluginFixturePermissions(grants, reason: "Play with other players"), bot: bot)
    }
}

open class PluginExampleTestCase: PluginArchiveTestCase {
    public let source = "state context = [:]\non invoke(input) {}\nText(context.point)"

    public func entry(_ point: LoomPluginPoint, id: String? = nil, trigger: String? = nil) -> PluginFixtureJSON {
        var result: PluginFixtureJSON = ["id": id ?? point.rawValue.lowercased(), "point": point.rawValue, "document": "main", "title": "Example"]
        if let trigger { result["trigger"] = trigger }
        if point == .timer { result["interval"] = 60 }
        if point == .overlay { result["target"] = "chat" }
        return result
    }

    public func files(id: String = "org.example.tests", version: String = "1.0.0", source: String? = nil,
                       grants: [String] = [], entries: [PluginFixtureJSON]? = nil,
                       change: (inout PluginFixtureJSON) -> Void = { _ in }) throws -> [String: Data] {
        try pluginFixtureFiles(id: id, name: "Example", source: source ?? self.source, version: version,
                               permissions: pluginFixturePermissions(grants), entries: entries ?? [entry(.settings)], change: change)
    }
}

open class PluginOverlayTestCase: XCTestCase {
    public let pluginID = "org.example.overlay"
    public static let snow = """
    state context = [:]
    ZStack {
        Particles(birthRate: 6, lifetime: 12, velocity: 40, direction: 90, color: "#ffffff", image: "snowflake", size: 16, y: 0, height: 0, shape: "line").fillWidth().fillHeight().id("flakes")
        Rectangle().fillWidth().fillHeight().shader("shimmer", animated: true).opacity(0.2)
    }.fillWidth().fillHeight()
    """

    public func files(_ source: String, entries: [PluginFixtureJSON]? = nil, grants: [String] = ["ui.overlay"], version: String = "1.0.0") throws -> [String: Data] {
        try pluginFixtureFiles(id: pluginID, name: "Overlay", source: source, version: version,
                               permissions: pluginFixturePermissions(grants, required: true),
                               entries: entries ?? [["id": "snow", "point": "overlay", "document": "main", "title": "Snow", "target": "screen:audio.profileplayer"]])
    }

    public func refusal(_ source: String) -> String? {
        do {
            _ = try LoomPluginPackage(files: files(source))
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }
}
