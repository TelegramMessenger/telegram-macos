import CodeHighlightCore
import ContentDigest
import Foundation
import PlatformServices
import TelegramRust

final class CodeHighlightFailurePolicy {
    static let maximumFailures = 4096
    private let ledger: FailureLedger
    private let recovery = telegram_helper_rules(0, [1], 1).object ?? 0

    static var defaultPoisonFile: URL? {
        PlatformRegularFiles.failureLedger("CodeHighlight/failures.bin")
    }

    init(poisonFile: URL? = nil, build: String = PlatformRegularFiles.appBuild) {
        ledger = FailureLedger(at: poisonFile, build: build, maximumCount: Self.maximumFailures, replacing: ["poison-v2.bin", "poison-v2.bin.build"])
    }

    deinit { _ = loom_bridge_free(recovery) }

    private enum Event: UInt8 { case contains, crashed, transient, lost, succeeded }

    @discardableResult
    private func send(_ event: Event, _ key: String, language: String = "", now: TimeInterval = 0) -> [UInt8]? {
        var input: [UInt8] = [2, event.rawValue]
        input.append(littleEndian: now.bitPattern)
        for field in [language, key] {
            input.append(UInt8(truncatingIfNeeded: field.utf8.count))
            input.append(contentsOf: field.utf8)
        }
        return telegram_helper_rules(recovery, input, input.count).bytes
    }

    private static func digest(_ key: String) -> Data { Data(SHA256Digest.hash(Data(key.utf8))) }

    func contains(key: String, language: String, now: TimeInterval) -> Bool {
        send(.contains, key, language: language, now: now) != [0] || ledger.contains(Self.digest(key))
    }

    func record(key: String, language: String, now: TimeInterval) {
        guard !ledger.contains(Self.digest(key)) else { return }
        ledger.record(Self.digest(key))
        send(.crashed, key, language: language, now: now)
    }

    func recordTransient(key: String, now: TimeInterval) {
        send(.transient, key, now: now)
    }

    func recordLoss(key: String, language: String, now: TimeInterval) {
        if send(.lost, key, now: now) == [1] { record(key: key, language: language, now: now) }
    }

    func succeeded(key: String) {
        send(.succeeded, key)
    }
}
