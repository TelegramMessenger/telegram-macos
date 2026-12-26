import Foundation
#if !os(macOS)
import CallParts
import IsolatedProcess
import IsolatedServiceChecks
import PlatformServices
#endif

enum CallDecoderProgram {
    #if os(macOS)
    static func install() { UserDefaults.standard.register(defaults: ["CallsRemoteOpusAudio": false]) }
    static func remove() {}
    static func endSound() -> Bool { true }
    #else
    private static let folder = try! IsolatedHelperFolder.make(Dictionary(uniqueKeysWithValues: CallMedia.allCases.map { ($0.helper.name, "CallEngineTestHelper") }), files: libraries)
    #if os(Windows)
    private static let libraries = [URL(fileURLWithPath: ProcessInfo.processInfo.environment["CLIENT_CALLS_LIBRARY"]!).appendingPathComponent("call_media.dll")]
    #else
    private static let libraries: [URL] = []
    #endif

    static func running(_ media: CallMedia) -> [HelperProcesses.ID] { HelperProcesses.running(media.helper.name) }
    static func endSound() -> Bool { running(.audio).map(HelperProcesses.end) == [true] }

    static func install() { ProcessIsolatedBackend.install(directory: folder) }
    static func remove() { IsolatedHelperFolder.remove(folder) }
    #endif
}
