import CodeHighlightCore
import ContentDigest
import Foundation
import PlatformServices

struct CodeHighlightFailurePolicy {
    static let maximumFailures = HighlightRecovery.maximumFailures
    private let ledger: FailureLedger
    private var recovery = HighlightRecovery()

    static var defaultPoisonFile: URL? {
        PlatformRegularFiles.failureLedger("CodeHighlight/failures.bin")
    }

    init(poisonFile: URL? = nil, build: String = PlatformRegularFiles.appBuild) {
        ledger = FailureLedger(at: poisonFile, build: build, maximumCount: Self.maximumFailures, replacing: ["poison-v2.bin", "poison-v2.bin.build"])
    }

    private static func digest(_ key: String) -> Data { Data(SHA256Digest.hash(Data(key.utf8))) }

    func contains(key: String, language: String, now: TimeInterval) -> Bool {
        recovery.contains(key: key, language: language, now: now) || ledger.contains(Self.digest(key))
    }

    mutating func record(key: String, language: String, now: TimeInterval) {
        guard !ledger.contains(Self.digest(key)) else { return }
        ledger.record(Self.digest(key))
        recovery.crashed(key: key, language: language, now: now)
    }

    mutating func recordTransient(key: String, now: TimeInterval) {
        recovery.recordTransient(key: key, now: now)
    }

    mutating func recordLoss(key: String, language: String, now: TimeInterval) {
        if recovery.recordLoss(key: key, now: now) { record(key: key, language: language, now: now) }
    }

    mutating func succeeded(key: String) {
        recovery.succeeded(key: key)
    }
}
