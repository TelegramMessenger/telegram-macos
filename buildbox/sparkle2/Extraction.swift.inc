import Foundation
import Security
import CommonCrypto
import CryptoKit

private let SUSparkleErrorDomain = "SUSparkleErrorDomain"
enum SUError: Int {
    case signatureError = 3001
    case unarchivingError = 3000
}
private final class Atomic<T> {
    private let lock = NSLock()
    private var value: T
    init(value: T) { self.value = value }
    func with<R>(_ body: (T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(value)
    }
    func modify(_ body: (T) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        value = body(value)
        return value
    }
}
@_silgen_name("TGCompareVersions")
private func compareVersions(_ left: UnsafePointer<CChar>, _ right: UnsafePointer<CChar>) -> Int32
private struct SUStandardVersionComparator {
    func compareVersion(_ left: String, toVersion right: String) -> ComparisonResult {
        return ComparisonResult(rawValue: Int(compareVersions(left, right)))!
    }
}
struct TelegramArchiveItem {
    let isDeltaUpdate: Bool
    let propertiesDictionary: [AnyHashable: Any]
}
private var installationHost: Bundle!

@_cdecl("TGExtractUpdate")
func extractTelegramUpdate(_ archive: UnsafePointer<CChar>, _ destination: UnsafePointer<CChar>, _ oldHost: UnsafePointer<CChar>, _ signature: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let archive = String(cString: archive)
    let destination = String(cString: destination)
    guard let bundle = Bundle(path: String(cString: oldHost)) else { return strdup("Invalid installed application") }
    installationHost = bundle
    #if DEBUG
    let environment = ProcessInfo.processInfo.environment
    UpdateArchive.labRequirement = environment["TG_UPDATE_ARCH_LAB_REQUIREMENT"]
    UpdateArchive.labDeltaHelper = environment["TG_UPDATE_ARCH_LAB_DELTA_HELPER"]
    UpdateArchive.labHelperTimeout = environment["TG_UPDATE_ARCH_LAB_HELPER_TIMEOUT"].flatMap(TimeInterval.init)
    UpdateArchive.labReplaceDownloadedDelta = environment["TG_UPDATE_ARCH_LAB_REPLACE_DELTA"]
    UpdateArchive.labTamperClone = environment["TG_UPDATE_ARCH_LAB_TAMPER_CLONE"] == "1"
    UpdateArchive.labReport = { line in
        if let output = environment["TG_UPDATE_ARCH_LAB"] {
            let previous = (try? String(contentsOfFile: output)) ?? ""
            try? (previous + line + "\n").write(toFile: output, atomically: true, encoding: .utf8)
        }
    }
    UpdateArchive.labReport?("extraction-root " + destination)
    #endif
    let host = UpdateHost(bundle: bundle)
    let item = TelegramArchiveItem(isDeltaUpdate: archive.hasSuffix(".delta"), propertiesDictionary: ["enclosure": ["sparkle:edSignature": String(cString: signature), UpdateArchitecture.baseCodeDirectoryHashKey: UpdateArchitecture.codeDirectoryHash(bundle.bundleURL) ?? ""]])
    switch UpdateArchive.extract(archivePath: archive, updateDirectory: destination, item: item, host: host) {
    case .success: return nil
    case let .failure(error):
        #if DEBUG
        UpdateArchive.labReport?("rejected \(item.isDeltaUpdate ? "delta" : "archive"): \(error.localizedDescription)")
        #endif
        return strdup(error.localizedDescription)
    }
}

@_cdecl("TGVerifyUpdate")
func verifyTelegramUpdate(_ app: UnsafePointer<CChar>, _ oldHost: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    guard let bundle = Bundle(path: String(cString: oldHost)) else { return strdup("Invalid installed application") }
    let directory = (String(cString: app) as NSString).deletingLastPathComponent
    return UpdateArchive.verifyExtracted(updateDirectory: directory, host: UpdateHost(bundle: bundle)).flatMap { strdup($0) }
}
