import argparse
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--repeat', type=int, default=1)
parser.add_argument('--scratch', type=Path)
parser.add_argument('--filter')
args = parser.parse_args()
sources = root / 'tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent'
tests = root / 'tools/agent-harness/Packages/LocalAgent/Tests/LocalAgentTests'
with tempfile.TemporaryDirectory(prefix='assistant-storage-tests-') as temporary:
    package = args.scratch or Path(temporary)
    (package / 'Sources/LocalAgent').mkdir(parents=True, exist_ok=True)
    (package / 'Tests').mkdir(exist_ok=True)
    (package / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "AssistantStorage", platforms: [.macOS(.v10_13)], dependencies: [.package(name: "ImageDecodeXPC", path: "__IMAGE_DECODE_PACKAGE__")], targets: [.target(name: "LocalAgent", dependencies: [.product(name: "ImageDecodeXPC", package: "ImageDecodeXPC")]), .testTarget(name: "StorageTests", dependencies: ["LocalAgent", .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"), .product(name: "ImageDecodeServer", package: "ImageDecodeXPC")], path: "Tests")])
'''.replace('__IMAGE_DECODE_PACKAGE__', str(root / 'packages/ImageDecodeXPC')))
    for name in ['AIAssistantEncryptedStorage', 'AIAssistantStoredFile', 'AIAssistantHistory', 'AIAssistantConversations', 'LocalWebWidgetState', 'LocalWebWidget', 'AIAgentAuditLog', 'LocalAgentHookDelivery', 'LocalAgentAppHooks', 'LocalAgentPasscodeGate', 'AIAssistantCallAudio']:
        source = (sources / (name + '.swift')).read_text().replace('import TelegramCore\n', '')
        (package / 'Sources/LocalAgent' / (name + '.swift')).write_text(source)
    cache_source = (root / 'packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantMediaCache.swift').read_text()
    for imported in ['Postbox', 'TelegramCore', 'SwiftSignalKit', 'LocalAgent']:
        cache_source = cache_source.replace('import ' + imported + '\n', '')
    (package / 'Sources/LocalAgent/AIAssistantMediaCache.swift').write_text(cache_source)
    (package / 'Tests/MediaCacheTests.swift').write_text(Path(__file__).with_name('MediaCacheTests.swift').read_text())
    chat_contents = (root / 'packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift').read_text()
    recovery = chat_contents[chat_contents.index('    func recoverSavedRequest() {'):chat_contents.index('    private var failedPrompt: String?')]
    fixture = Path(__file__).with_name('PromptRecoveryTests.swift').read_text().replace('__RECOVERY_METHOD__', recovery)
    (package / 'Tests/PromptRecoveryTests.swift').write_text(fixture)
    (package / 'Sources/LocalAgent/Stubs.swift').write_text('''import Foundation
struct Logger {
    static let shared = Logger()
    func log(_ tag: String, _ text: String) {}
}
public struct LocalAgentGroup {
    let id: Int
    let name: String
    let members: [Int]
    let created: Date?
    public init(id: Int, name: String, members: [Int], created: Date?) { self.id = id; self.name = name; self.members = members; self.created = created }
}
enum AIAssistantMarkdown {
    static func parse(_ text: String, display: Bool, arriving: Bool) -> (text: String, entities: [Int]) { return (text, []) }
}
extension String { var lastPathComponent: String { return (self as NSString).lastPathComponent } }
public enum LocalAgentPermissions { public static var defaultURL: URL { FileManager.default.temporaryDirectory.appendingPathComponent("unused-storage-tests") } }
public enum LocalAgentActionError: Error { case declined, disabled, passcodeLocked, notAllowed(String), blocked(String), failed(String) }
public struct MediaResourceId: Hashable { let stringRepresentation: String }
public struct LocalFileMediaResource {
    let fileId: Int64
    var id: MediaResourceId { MediaResourceId(stringRepresentation: "local-file-" + String(fileId)) }
}
final class TestRemoval {
    let remove: () -> Void
    init(_ remove: @escaping () -> Void) { self.remove = remove }
    func start(completed: () -> Void) -> NSObject { remove(); completed(); return NSObject() }
}
public final class MediaBox {
    let basePath: String
    private var suspended = Set<MediaResourceId>()
    func suspendResourceStorage(_ ids: [MediaResourceId]) { suspended.formUnion(ids) }
    func resumeResourceStorage(_ id: MediaResourceId) { suspended.remove(id) }
    init(basePath: String) { self.basePath = basePath; try? FileManager.default.createDirectory(atPath: basePath, withIntermediateDirectories: true) }
    func storeResourceData(_ id: MediaResourceId, data: Data, synchronous: Bool) { guard !suspended.contains(id) else { return }; try? data.write(to: URL(fileURLWithPath: basePath).appendingPathComponent(id.stringRepresentation)) }
    func completedResourcePath(_ resource: LocalFileMediaResource) -> String? { let path = URL(fileURLWithPath: basePath).appendingPathComponent(resource.id.stringRepresentation).path; return FileManager.default.fileExists(atPath: path) ? path : nil }
    func trackResourceStorage(_ id: MediaResourceId) {}
    func purgeResourceStorage(_ ids: [MediaResourceId], scanDirectories: Bool = false, completion: @escaping () -> Void = {}) {
        suspended.formUnion(ids)
        let cache = URL(fileURLWithPath: basePath).appendingPathComponent("cache")
        let cached = (try? FileManager.default.contentsOfDirectory(atPath: cache.path)) ?? []
        for id in ids {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: basePath).appendingPathComponent(id.stringRepresentation))
            for name in cached where name.hasPrefix(id.stringRepresentation + ":") { try? FileManager.default.removeItem(at: cache.appendingPathComponent(name)) }
        }
        completion()
    }
    func removeCachedResources(_ ids: [MediaResourceId], force: Bool, notify: Bool) -> TestRemoval {
        return TestRemoval { for id in ids { try? FileManager.default.removeItem(at: URL(fileURLWithPath: self.basePath).appendingPathComponent(id.stringRepresentation)) } }
    }
}
''')
    for name in ['AIAssistantTestStorage', 'AIAssistantDamagedStorageTests', 'AIAssistantConversationsTests', 'AIAssistantNamedAttachmentTests', 'AIAssistantEncryptedStorageTests', 'AIAssistantKeyRotationTests', 'LocalAgentHookDeliveryTests', 'LocalWebWidgetTests']:
        (package / 'Tests' / (name + '.swift')).write_text((tests / (name + '.swift')).read_text())
    history_tests = (tests / 'AIAssistantTests.swift').read_text()
    history_tests = history_tests[history_tests.index('final class AIAssistantHistoryTests'):history_tests.index('final class AIAssistantConnectionTests')] + history_tests[history_tests.index('final class AIAssistantWidgetTests'):]
    (package / 'Tests/HistoryTests.swift').write_text('import XCTest\n@testable import LocalAgent\n' + history_tests)
    state_tests = (tests / 'LocalWebWidgetStateTests.swift').read_text()
    (package / 'Tests/LocalWebWidgetStateTests.swift').write_text(state_tests)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(package / ".modules"), SWIFTPM_MODULECACHE_OVERRIDE=str(package / ".modules"))
    for iteration in range(args.repeat):
        command = ['swift', 'test', '--package-path', str(package), '--scratch-path', str(package / '.build'), '--disable-sandbox', '--jobs', '4', '--build-system', 'native', '--skip', 'testPreviewDescribesVoiceAndStripsMarkdown|testLocalStorageSurvivesAReloadOnAnOpaqueOrigin', '-Xswiftc', '-module-cache-path', '-Xswiftc', str(package / '.modules')]
        if args.filter:
            command += ['--filter', args.filter]
        result = subprocess.run(command, env=environment)
        if result.returncode:
            raise SystemExit(result.returncode)
