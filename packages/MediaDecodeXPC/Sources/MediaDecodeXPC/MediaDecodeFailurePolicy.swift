import ContentDigest
import Foundation
import PlatformServices

struct MediaDecodeFailurePolicy {
    private let ledger: FailureLedger, late = FailureLedger(at: nil, maximumCount: 8192)

    static var defaultPoisonFile: URL? { PlatformRegularFiles.failureLedger("MediaDecode/failures.bin") }

    init(poisonFile: URL? = nil, build: String = PlatformRegularFiles.appBuild, maximumCount: Int = 8192) {
        ledger = FailureLedger(at: poisonFile, build: build, maximumCount: maximumCount, replacing: ["poison-v1.txt"])
    }

    private static func key(_ name: String) -> Data { Data(SHA256Digest.hash(Data(name.utf8))) }

    func contains(_ key: String) -> Bool { [ledger, late].contains { $0.contains(Self.key(key)) } }

    func contains(fingerprint: String) -> Bool { contains("fingerprint:" + fingerprint) }
    func contains(fingerprint: String, digest: String) -> Bool { contains(fingerprint + ":" + digest) }

    func refuses(_ keys: [String]) -> Bool {
        let keys = keys.map(Self.key), list = [ledger, late].first { keys.contains(where: $0.contains) }
        return list?.record(keys) != nil
    }

    func record(key: String, isLate: Bool = false) { (isLate ? late : ledger).record(Self.key(key)) }

    func record(fingerprint: String, digest: String, isLate: Bool = false) {
        (isLate ? late : ledger).record([Self.key(fingerprint + ":" + digest), Self.key("fingerprint:" + fingerprint)], together: true)
    }
}
