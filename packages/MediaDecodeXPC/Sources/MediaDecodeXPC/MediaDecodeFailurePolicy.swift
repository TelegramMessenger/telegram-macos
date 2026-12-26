import ContentDigest
import Foundation
import PlatformServices

struct MediaDecodeFailurePolicy {
    private let ledger: FailureLedger

    static var defaultPoisonFile: URL? {
        PlatformRegularFiles.failureLedger("MediaDecode/failures.bin")
    }

    init(poisonFile: URL? = nil, build: String = PlatformRegularFiles.appBuild, maximumCount: Int = 8192) {
        ledger = FailureLedger(at: poisonFile, build: build, maximumCount: maximumCount, replacing: ["poison-v1.txt"])
    }

    private static func key(_ name: String) -> Data { Data(SHA256Digest.hash(Data(name.utf8))) }

    func contains(_ key: String) -> Bool { ledger.contains(Self.key(key)) }

    func contains(fingerprint: String) -> Bool { ledger.contains(Self.key("fingerprint:" + fingerprint)) }

    func contains(fingerprint: String, digest: String) -> Bool { ledger.contains(Self.key(fingerprint + ":" + digest)) }

    func record(key: String) { ledger.record(Self.key(key)) }

    func record(fingerprint: String, digest: String) {
        ledger.record([Self.key(fingerprint + ":" + digest), Self.key("fingerprint:" + fingerprint)])
    }
}
