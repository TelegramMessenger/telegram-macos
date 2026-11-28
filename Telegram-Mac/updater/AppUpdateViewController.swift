#if !APP_STORE

import Cocoa
import TGUIKit
import TelegramCore

import Postbox
import SwiftSignalKit
import Sparkle
import CrashRecoveryUI
import AppAnalytics
import CommonCrypto
import CryptoKit



final class TelegramUpdater {
    var domain: String?
    var host: String?
}

final class UpdateHost {
    let bundle: Bundle
    var bundlePath: String? { bundle.bundlePath }
    var version: String? { bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String }
    init(bundle: Bundle) { self.bundle = bundle }
}

@objc private protocol UpdateAppcastFactory {
    static func configureUpdater(_ updater: SPUUpdater, identifier: String)
    static func setRelaunch(_ relaunch: Bool, forUpdater updater: SPUUpdater)
    static func appcast(withData data: Data, hostVersion: String) -> SUAppcast?
    static func item(withProperties properties: NSDictionary, hostVersion: String) -> SUAppcastItem?
}

enum UpdateAppcast {
    fileprivate static var factory: UpdateAppcastFactory.Type? {
        guard let type = NSClassFromString("TelegramAppcastFactory") else { return nil }
        return unsafeBitCast(type, to: UpdateAppcastFactory.Type.self)
    }

    static func parse(_ verifiedData: Data, hostVersion: String) -> SUAppcast? {
        return factory?.appcast(withData: verifiedData, hostVersion: hostVersion)
    }

    static func item(_ properties: [AnyHashable: Any], hostVersion: String = "0") -> SUAppcastItem? {
        return factory?.item(withProperties: properties as NSDictionary, hostVersion: hostVersion)
    }

    static func eligible(_ item: SUAppcastItem) -> Bool {
        return !item.isForbidden && !item.isDeltaUpdate && !item.isInformationOnlyUpdate && item.isMacOsUpdate && item.minimumOperatingSystemVersionIsOK && item.maximumOperatingSystemVersionIsOK && item.minimumUpdateVersionIsOK && item.arm64HardwareRequirementIsOK
    }

    static func hasNewerUpdate(in appcast: SUAppcast, than version: String) -> Bool {
        return appcast.items.contains { eligible($0) && SUStandardVersionComparator().compareVersion(version, toVersion: $0.versionString) == .orderedAscending }
    }
}

extension SUAppcastItem {
    private var enclosureAttributes: [String: Any] {
        return (propertiesDictionary["enclosure"] as? [String: Any]) ?? [:]
    }

    var isCritical: Bool {
        return (enclosureAttributes["critical"] as? String) == "true"
    }

    var isForbidden: Bool {
        return (enclosureAttributes["forbidden"] as? String) == "true"
    }

    fileprivate var internalUrl: String? {
        return enclosureAttributes["internalUrl"] as? String
    }

    fileprivate var environment: String? {
        return enclosureAttributes["environment"] as? String
    }

    fileprivate var fileName: String? {
        return enclosureAttributes["fileName"] as? String
    }

    func withoutNativeDeltas() -> SUAppcastItem {
        var properties = propertiesDictionary
        properties.removeValue(forKey: "sparkle:deltas")
        return UpdateAppcast.item(properties) ?? SUAppcastItem.empty()
    }

    var updateText: String {
        return plainUpdateText(itemDescription ?? "")
    }

    var versionTitle: String {
        return "Version \(self.displayVersionString) (\(self.versionString))"
    }
}

func plainUpdateText(_ description: String) -> String {
    var text = description.replacingOccurrences(of: "<br\\s*/?>|</p>|</li>|</div>", with: "\n", options: [.regularExpression, .caseInsensitive])
    text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    let entities: [(String, String)] = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")]
    for (entity, value) in entities {
        text = text.replacingOccurrences(of: entity, with: value)
    }
    while let range = text.range(of: "   ") {
        text = text.replacingOccurrences(of: "   ", with: "  ", options: [], range: range)
    }
    text = text.replacingOccurrences(of: "•", with: "\n•")
    while text.first == "\n" {
        text.removeFirst()
    }
    text = text.replacingOccurrences(of: "\t", with: "  ")
    return text
}

private final class UpdateFeedDownload: NSObject, URLSessionDataDelegate {
    static let maximumSize = 8 << 20
    #if DEBUG
    static var labProtocols: [AnyClass]?
    #endif
    private let lock = NSLock()
    private var data = Data()
    private var session: URLSession?
    private var completion: ((Result<Data, Error>) -> Void)?

    static var sizeError: NSError {
        return UpdateArchive.failure(.downloadError, "The update feed exceeds the 8 MiB size limit")
    }

    static func read(_ url: URL) throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw UpdateArchive.failure(.downloadError, "The update feed is not a regular file")
        }
        guard info.st_size <= maximumSize else {
            throw sizeError
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let count = Darwin.read(descriptor, &buffer, min(buffer.count, maximumSize - data.count + 1))
            if count == 0 {
                return data
            }
            if count < 0 && errno == EINTR {
                continue
            }
            guard count >= 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            guard count <= maximumSize - data.count else {
                throw sizeError
            }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    init(request: URLRequest, completion: @escaping (Result<Data, Error>) -> Void) {
        self.completion = completion
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        #if DEBUG
        if let labProtocols = Self.labProtocols {
            configuration.protocolClasses = labProtocols
        }
        #endif
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        self.session = session
        session.dataTask(with: request).resume()
    }

    func cancel() {
        lock.lock()
        completion = nil
        data = Data()
        let session = self.session
        self.session = nil
        lock.unlock()
        session?.invalidateAndCancel()
    }

    private func finish(_ error: Error?) {
        lock.lock()
        let completion = self.completion
        self.completion = nil
        let result: Result<Data, Error> = error.map { .failure($0) } ?? .success(data)
        data = Data()
        let session = self.session
        self.session = nil
        lock.unlock()
        session?.invalidateAndCancel()
        if let completion = completion {
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            completionHandler(.cancel)
            finish(UpdateArchive.failure(.downloadError, "Downloading the update feed failed"))
            return
        }
        guard response.expectedContentLength <= Self.maximumSize else {
            completionHandler(.cancel)
            finish(Self.sizeError)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard completion != nil else {
            lock.unlock()
            return
        }
        guard data.count <= Self.maximumSize - self.data.count else {
            lock.unlock()
            finish(Self.sizeError)
            return
        }
        self.data.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(error)
    }
}

enum SignedUpdateFeed {
    private static let prefix = Data("<!-- sparkle-signatures:\n".utf8)
    static let productionPublicKey = "1kFPVqhl5OcffO9FgaRP375S+5Lqr6T0mIcXla57QGA="
    #if DEBUG
    static var labPublicKey: String?
    #endif

    static var publicKey: String {
        #if DEBUG
        if let labPublicKey = labPublicKey {
            return labPublicKey
        }
        #endif
        return Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? productionPublicKey
    }

    static func content(_ data: Data, publicKey: String, useLegacyVerifier: Bool = false) -> Data? {
        guard data.count <= 8 << 20, let key = Data(base64Encoded: publicKey), key.count == 32,
              let marker = data.range(of: prefix, options: .backwards),
              let trailer = String(data: data[marker.upperBound...], encoding: .utf8) else {
            return nil
        }
        let lines = trailer.components(separatedBy: "\n")
        guard lines.count == 4, lines[0].hasPrefix("edSignature: "), lines[1].hasPrefix("length: "), lines[2] == "-->", lines[3].isEmpty,
              let signature = Data(base64Encoded: String(lines[0].dropFirst("edSignature: ".count))), signature.count == 64,
              let length = Int(lines[1].dropFirst("length: ".count)), length == marker.lowerBound else {
            return nil
        }
        let content = data.subdata(in: 0 ..< length)
        return verify(content, signature: signature.base64EncodedString(), publicKey: publicKey, useLegacyVerifier: useLegacyVerifier) ? content : nil
    }

    static func verify(_ content: Data, signature: String, publicKey: String, useLegacyVerifier: Bool = false) -> Bool {
        guard let key = Data(base64Encoded: publicKey), key.count == 32,
              let signature = Data(base64Encoded: signature), signature.count == 64 else {
            return false
        }
        if #available(macOS 10.15, *), !useLegacyVerifier {
            return (try? Curve25519.Signing.PublicKey(rawRepresentation: key))?.isValidSignature(signature, for: content) == true
        }
        return verifyLegacy(content, signature: signature.base64EncodedString(), publicKey: publicKey)
    }

    private static func verifyLegacy(_ content: Data, signature: String, publicKey: String) -> Bool {
        guard let signature = Data(base64Encoded: signature), signature.count == 64,
              let key = Data(base64Encoded: publicKey), key.count == 32,
              let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "TGVerifyEd25519") else { return false }
        typealias Verify = @convention(c) (UnsafePointer<UInt8>, UnsafePointer<UInt8>, Int, UnsafePointer<UInt8>) -> Int32
        let verify = unsafeBitCast(symbol, to: Verify.self)
        return signature.withUnsafeBytes { signature in
            key.withUnsafeBytes { key in
                content.withUnsafeBytes { bytes in
                    var empty: UInt8 = 0
                    return withUnsafePointer(to: &empty) { fallback in
                        verify(signature.baseAddress!.assumingMemoryBound(to: UInt8.self), bytes.baseAddress?.assumingMemoryBound(to: UInt8.self) ?? fallback, bytes.count, key.baseAddress!.assumingMemoryBound(to: UInt8.self)) == 1
                    }
                }
            }
        }
    }

}

enum UpdateArchitecture {
    #if DEBUG
    static var labOverride: String?
    static var labKeepsUniversal = false
    static var labTranslated: Bool?
    static var labSystemVersion: OperatingSystemVersion?
    static var labArm64Xz: Bool?
    static var labProbeTool: String?
    #endif

    struct HostFacts {
        let extractsArm64Xz: Bool
        let codeDirectoryHash: String?

        static let unknown = HostFacts(extractsArm64Xz: false, codeDirectoryHash: nil)
    }

    static let arm64XzVariant = "arm64Bcj"
    private static let maximumDeltas = 8
    private static let arm64XzProbe = Data(base64Encoded: "/Td6WFoAAATm1rRGAgEKACEBAACqUqc54Cf/AH1uADgcieYjQUOwkQvlY8OGgFuZx5Qcj02EngOJPNaI3ZTJGLxuRLeYNDmBbIWozyZrPZ2uPyiZ03s7LmMYCj4+z/8GrUy+p3iXoDhor44jTfESaw6K1Fc215ceoJjvAC8mxxE2NzRBs+XTZf6BQp4dQuCJGQDTcQ36QGjJM6wAAAAAAI2NrQi/moq1AAGZAYBQAABtIrlFscRn+wIAAAAABFla") ?? Data()
    private static let arm64XzProbeContents = Data("telegram arm64 xz probe\n".utf8)
    private static let arm64XzSupport = Atomic<Bool?>(value: nil)

    enum Fallback: CaseIterable {
        case fullArchive
        case plainArchive
        case universal
    }

    private static let universalOnlyKey = "telegram.updater.universalOnlyVersions"
    private static let plainArchiveKey = "telegram.updater.plainArm64Versions"
    private static let fullArchiveKey = "telegram.updater.noDeltaVersions"

    static let universalFallbackVersions = Atomic<Set<String>>(value: Set(UserDefaults.standard.stringArray(forKey: universalOnlyKey) ?? []))
    static let plainArchiveVersions = Atomic<Set<String>>(value: Set(UserDefaults.standard.stringArray(forKey: plainArchiveKey) ?? []))
    static let fullArchiveVersions = Atomic<Set<String>>(value: Set(UserDefaults.standard.stringArray(forKey: fullArchiveKey) ?? []))

    private static func marks(_ fallback: Fallback) -> (versions: Atomic<Set<String>>, key: String) {
        switch fallback {
        case .fullArchive:
            return (fullArchiveVersions, fullArchiveKey)
        case .plainArchive:
            return (plainArchiveVersions, plainArchiveKey)
        case .universal:
            return (universalFallbackVersions, universalOnlyKey)
        }
    }

    private static func store(_ versions: Set<String>, key: String) {
        if versions.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(versions.sorted(), forKey: key)
        }
    }

    private static let xzArchiveName = "Telegram.app.tar.xz"
    static let deltaArchiveName = "Telegram.app.delta"

    static func archiveName(_ item: SUAppcastItem?) -> String? {
        guard let item = item else {
            return nil
        }
        if item.isDeltaUpdate || item.fileURL?.path.hasSuffix(".delta") == true {
            return deltaArchiveName
        }
        guard let path = item.fileURL?.path, path.hasSuffix(".tar.xz") else {
            return nil
        }
        return xzArchiveName
    }

    static func extractsArm64XzArchives() -> Bool {
        #if DEBUG
        if let labArm64Xz = labArm64Xz {
            return labArm64Xz
        }
        #endif
        if let known = arm64XzSupport.with({ $0 }) {
            return known
        }
        let supported = probeArm64Xz()
        _ = arm64XzSupport.swap(supported)
        return supported
    }

    private static func probeArm64Xz() -> Bool {
        var tool = "/usr/bin/tar"
        #if DEBUG
        if let labProbeTool = labProbeTool {
            tool = labProbeTool
        }
        #endif
        let process = Process()
        let exited = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["-x", "-O", "-f", "-"]
        process.terminationHandler = { _ in
            exited.signal()
        }
        process.environment = [:]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        input.fileHandleForWriting.write(arm64XzProbe)
        input.fileHandleForWriting.closeFile()
        guard exited.wait(timeout: .now() + 2.0) == .success else {
            process.terminate()
            return false
        }
        let extracted = output.fileHandleForReading.readDataToEndOfFile()
        return process.terminationReason == .exit && process.terminationStatus == 0 && extracted == arm64XzProbeContents
    }

    static func needsHostFacts(_ appcast: SUAppcast) -> Bool {
        #if DEBUG
        if labKeepsUniversal {
            return false
        }
        #endif
        guard current == "arm64", !isTranslated else {
            return false
        }
        return appcast.items.contains { item in
            guard let enclosure = item.propertiesDictionary["enclosure"] as? [String: String] else {
                return false
            }
            return enclosure[arm64XzVariant + "Url"] != nil || enclosure["arm64Delta0From"] != nil
        }
    }

    static func hostFacts(bundleURL: URL?) -> HostFacts {
        return HostFacts(extractsArm64Xz: extractsArm64XzArchives(), codeDirectoryHash: bundleURL.flatMap(codeDirectoryHash))
    }

    static func codeDirectoryHash(_ url: URL) -> String? {
        var code: SecStaticCode?
        var information: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let staticCode = code, SecCodeCopySigningInformation(staticCode, [], &information) == errSecSuccess, let unique = (information as NSDictionary?)?[kSecCodeInfoUnique as String] as? Data, !unique.isEmpty else {
            return nil
        }
        return unique.map { String(format: "%02x", $0) }.joined()
    }

    static var extractsXzArchives: Bool {
        let minimum = OperatingSystemVersion(majorVersion: 10, minorVersion: 15, patchVersion: 0)
        #if DEBUG
        if let labSystemVersion = labSystemVersion {
            return (labSystemVersion.majorVersion, labSystemVersion.minorVersion) >= (minimum.majorVersion, minimum.minorVersion)
        }
        #endif
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(minimum)
    }

    static func retriesWithUniversal(_ error: Error?) -> Bool {
        var current = error as NSError?
        let codes: [SUError] = [.downloadError, .unarchivingError, .signatureError, .validationError]
        for _ in 0 ..< 8 {
            guard let error = current else { return false }
            if error.domain == SUSparkleErrorDomain && codes.contains(where: { Int($0.rawValue) == error.code }) { return true }
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    static var isTranslated: Bool {
        #if DEBUG
        if let labTranslated = labTranslated {
            return labTranslated
        }
        #endif
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &value, &size, nil, 0) == 0 && value == 1
    }

    static var current: String {
        #if DEBUG
        if let labOverride = labOverride {
            return labOverride
        }
        #endif
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    private static let enclosureKeys: [(key: String, suffix: String)] = [
        ("url", "Url"),
        ("length", "Length"),
        ("sparkle:dsaSignature", "DsaSignature"),
        ("sparkle:edSignature", "EdSignature"),
        ("fileName", "FileName"),
        ("internalUrl", "InternalUrl")
    ]

    private static func swapped(_ enclosure: [String: String], variant: String) -> [String: String]? {
        var archEnclosure = enclosure
        for (key, suffix) in enclosureKeys where enclosure[key] != nil {
            guard let value = enclosure[variant + suffix], !value.isEmpty else {
                return nil
            }
            archEnclosure[key] = value
        }
        return archEnclosure
    }

    static let baseCodeDirectoryHashKey = "telegramBaseCDHash"

    private static func delta(_ enclosure: [String: String], version: String, installedVersion: String?, codeDirectoryHash: String?) -> [String: String]? {
        guard let installedVersion = installedVersion, let codeDirectoryHash = codeDirectoryHash else {
            return nil
        }
        for index in 0 ..< maximumDeltas {
            let prefix = "arm64Delta\(index)"
            guard let from = enclosure[prefix + "From"] else {
                break
            }
            guard from == installedVersion, enclosure[prefix + "CDHash"]?.lowercased() == codeDirectoryHash else {
                continue
            }
            var delta = ["sparkle:deltaFrom": from, "sparkle:version": version, baseCodeDirectoryHashKey: codeDirectoryHash]
            for (key, suffix) in enclosureKeys where enclosure[key] != nil {
                guard let value = enclosure[prefix + suffix], !value.isEmpty else {
                    return nil
                }
                delta[key] = value
            }
            if let shortVersion = enclosure["sparkle:shortVersionString"] {
                delta["sparkle:shortVersionString"] = shortVersion
            }
            return delta
        }
        return nil
    }

    static func item(_ item: SUAppcastItem, architecture: String, domain: String?, facts: HostFacts, installedVersion: String?, allowsArm64Xz: Bool, allowsDelta: Bool) -> (item: SUAppcastItem, variant: String)? {
        let version = item.versionString
        let properties = item.propertiesDictionary
        guard let enclosure = properties["enclosure"] as? [String: String] else {
            return nil
        }
        let variants = architecture == "arm64" && facts.extractsArm64Xz && allowsArm64Xz ? [arm64XzVariant, architecture] : [architecture]
        for variant in variants {
            guard let archEnclosure = swapped(enclosure, variant: variant) else {
                continue
            }
            var archProperties = properties
            archProperties["enclosure"] = archEnclosure
            archProperties.removeValue(forKey: "sparkle:deltas")
            if architecture == "arm64", allowsDelta, let delta = delta(enclosure, version: version, installedVersion: installedVersion, codeDirectoryHash: facts.codeDirectoryHash) {
                archProperties["sparkle:deltas"] = [delta]
            }
            guard let archItem = UpdateAppcast.item(archProperties, hostVersion: installedVersion ?? "0") else {
                continue
            }
            if archiveName(archItem) != nil && !extractsXzArchives {
                return nil
            }
            return (archItem, variant)
        }
        return nil
    }

    private static func strippingNativeDeltas(_ item: SUAppcastItem, domain: String?) -> SUAppcastItem? {
        let properties = item.propertiesDictionary
        guard properties["sparkle:deltas"] != nil || !(item.deltaUpdates?.isEmpty ?? true) else {
            return item
        }
        var stripped = properties
        stripped.removeValue(forKey: "sparkle:deltas")
        return UpdateAppcast.item(stripped)
    }

    static func items(_ input: [SUAppcastItem], domain: String?, installedVersion: String?, facts: HostFacts) -> (items: [SUAppcastItem], archVariants: [String: String]) {
        if let installedVersion = installedVersion {
            forgetFallbacks(notNewerThan: installedVersion)
        }
        var keepsUniversal = isTranslated
        #if DEBUG
        if labKeepsUniversal {
            keepsUniversal = true
        }
        #endif
        let architecture = self.current
        let universalVersions = universalFallbackVersions.with { $0 }
        let plainVersions = plainArchiveVersions.with { $0 }
        let fullVersions = fullArchiveVersions.with { $0 }
        var archVariants: [String: String] = [:]
        let items = input.compactMap { item -> SUAppcastItem? in
            let version = item.versionString
            if !keepsUniversal, !universalVersions.contains(version), let chosen = self.item(item, architecture: architecture, domain: domain, facts: facts, installedVersion: installedVersion, allowsArm64Xz: !plainVersions.contains(version), allowsDelta: !fullVersions.contains(version)) {
                archVariants[version] = chosen.variant
                return chosen.item
            }
            return strippingNativeDeltas(item, domain: domain)
        }
        return (items, archVariants)
    }

    static func fallBack(version: String, to fallback: Fallback) -> Bool {
        let (marks, key) = self.marks(fallback)
        var inserted = false
        let versions = marks.modify { versions in
            var versions = versions
            inserted = versions.insert(version).inserted
            return versions
        }
        if inserted {
            store(versions, key: key)
        }
        return inserted
    }

    static func forgetFallbacks(olderThan selected: String) {
        forgetFallbacks { SUStandardVersionComparator().compareVersion($0, toVersion: selected) == .orderedAscending }
    }

    private static func forgetFallbacks(notNewerThan installed: String) {
        forgetFallbacks { SUStandardVersionComparator().compareVersion($0, toVersion: installed) != .orderedDescending }
    }

    private static func forgetFallbacks(where obsolete: @escaping (String) -> Bool) {
        for fallback in Fallback.allCases {
            let (marks, key) = self.marks(fallback)
            var changed = false
            let versions = marks.modify { versions in
                let kept = versions.filter { !obsolete($0) }
                changed = kept.count != versions.count
                return kept
            }
            if changed {
                store(versions, key: key)
            }
        }
    }

    #if DEBUG
    static func labResetUniversalOnly() {
        for fallback in Fallback.allCases {
            let (marks, key) = self.marks(fallback)
            _ = marks.swap(Set())
            store(Set(), key: key)
        }
    }
    #endif
}



enum UpdateArchive {
    #if DEBUG
    static var labRequirement: String?
    static var labReport: ((String) -> Void)?
    static var labDeltaHelper: String?
    static var labHelperTimeout: TimeInterval?
    static var labReplaceDownloadedDelta: String?
    static var labTamperClone = false
    #endif

    private static let deltaSizeLimit: off_t = 256 << 20
    private static let helperTimeout: TimeInterval = 600
    private static let helperTerminationGrace: TimeInterval = 2
    private static let validationTimeout: TimeInterval = 120
    private static let helperOutputLimit = 64 << 10
    private static let helperRelativePath = "Contents/Helpers/TelegramUpdateDelta"

    private enum SigningPolicy {
        case requirement(SecRequirement)
        case validIfSigned
        case unavailable(String)
    }

    static func failure(_ code: SUError, _ reason: String) -> NSError {
        return NSError(domain: SUSparkleErrorDomain, code: Int(code.rawValue), userInfo: [NSLocalizedDescriptionKey: reason])
    }

    static func extract(archivePath: String, updateDirectory: String, item: SUAppcastItem, host: UpdateHost) -> Result<NSObject, NSError> {
        let fileManager = FileManager.default
        let tool: String
        let arguments: [String]
        let suffix: String
        if item.isDeltaUpdate {
            (tool, arguments, suffix) = ("", [], ".delta")
        } else if archivePath.hasSuffix(".tar.xz") {
            (tool, arguments, suffix) = ("/usr/bin/tar", ["-x", "-f", "-", "-C", updateDirectory], ".tar.xz")
        } else if archivePath.hasSuffix(".zip") {
            (tool, arguments, suffix) = ("/usr/bin/ditto", ["-x", "-k", "-", updateDirectory], ".zip")
        } else {
            return .failure(failure(.unarchivingError, "Unsupported update archive \((archivePath as NSString).lastPathComponent)"))
        }
        let privateDirectory = ((updateDirectory as NSString).deletingLastPathComponent as NSString).appendingPathComponent("archive-" + UUID().uuidString)
        do {
            try fileManager.createDirectory(atPath: privateDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            return .failure(failure(.unarchivingError, "Can't create a private folder for the update archive: \(error.localizedDescription)"))
        }
        defer {
            try? fileManager.removeItem(atPath: privateDirectory)
        }
        let privateArchive = (privateDirectory as NSString).appendingPathComponent("update" + suffix)
        var downloaded = stat()
        guard lstat(archivePath, &downloaded) == 0, downloaded.st_mode & S_IFMT == S_IFREG, rename(archivePath, privateArchive) == 0 else {
            return .failure(failure(.unarchivingError, "The downloaded update is not a regular file"))
        }
        let descriptor = open(privateArchive, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else {
            return .failure(failure(.unarchivingError, "Can't open the downloaded update"))
        }
        defer {
            close(descriptor)
        }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, opened.st_mode & S_IFMT == S_IFREG else {
            return .failure(failure(.unarchivingError, "The downloaded update is not a regular file"))
        }
        if item.isDeltaUpdate {
            return extractDelta(descriptor: descriptor, downloaded: privateArchive, privateDirectory: privateDirectory, updateDirectory: updateDirectory, item: item, host: host)
        }
        guard let validator = validatedValidator(descriptor: descriptor, item: item, host: host) else {
            return .failure(failure(.signatureError, "The update archive's signature is not valid"))
        }
        var verified = stat()
        guard lstat(privateArchive, &verified) == 0, verified.st_dev == opened.st_dev, verified.st_ino == opened.st_ino, lseek(descriptor, 0, SEEK_SET) == 0 else {
            return .failure(failure(.signatureError, "The update archive changed while its signature was checked"))
        }
        guard let leftovers = try? fileManager.contentsOfDirectory(atPath: updateDirectory), leftovers.isEmpty, chmod(updateDirectory, 0o700) == 0 else {
            return .failure(failure(.unarchivingError, "The update folder is not empty or can't be made private"))
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.environment = [:]
        process.standardInput = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        do {
            try process.run()
        } catch {
            return .failure(failure(.unarchivingError, "Can't run \(tool): \(error.localizedDescription)"))
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            return .failure(failure(.unarchivingError, "Extracting the update failed with status \(process.terminationStatus)"))
        }
        if let problem = verifyExtracted(updateDirectory: updateDirectory, host: host) {
            return .failure(failure(.signatureError, problem))
        }
        return .success(validator)
    }

    private static func readAll(_ descriptor: Int32) -> Data? {
        guard lseek(descriptor, 0, SEEK_SET) == 0 else {
            return nil
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count == 0 {
                return data
            }
            if count < 0 {
                if errno == EINTR {
                    continue
                }
                return nil
            }
            guard off_t(data.count + count) <= deltaSizeLimit else {
                return nil
            }
            data.append(contentsOf: buffer[0 ..< count])
        }
    }

    private static func sha256(_ data: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { bytes in
            _ = CC_SHA256(bytes.baseAddress, CC_LONG(bytes.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func privatePipe() -> (read: Int32, write: Int32)? {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else {
            return nil
        }
        let reading = fcntl(ends[0], F_DUPFD_CLOEXEC, 10)
        let writing = fcntl(ends[1], F_DUPFD_CLOEXEC, 10)
        close(ends[0])
        close(ends[1])
        guard reading >= 0, writing >= 0 else {
            if reading >= 0 {
                close(reading)
            }
            if writing >= 0 {
                close(writing)
            }
            return nil
        }
        _ = fcntl(writing, F_SETNOSIGPIPE, 1)
        return (reading, writing)
    }

    private static func feed(_ data: Data, to descriptor: Int32) -> DispatchSemaphore {
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            data.withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress else {
                    return
                }
                var offset = 0
                while offset < bytes.count {
                    let written = write(descriptor, base + offset, bytes.count - offset)
                    if written < 0 && errno == EINTR {
                        continue
                    }
                    if written <= 0 {
                        break
                    }
                    offset += written
                }
            }
            close(descriptor)
            finished.signal()
        }
        return finished
    }

    private static func validatedValidator(descriptor: Int32, item: SUAppcastItem, host: UpdateHost) -> NSObject? {
        guard let bytes = try? Data(contentsOf: URL(fileURLWithPath: "/dev/fd/\(descriptor)"), options: .alwaysMapped) else { return nil }
        return validatedValidator(for: bytes, item: item, host: host)
    }

    private static func validatedValidator(for bytes: Data, item: SUAppcastItem, host: UpdateHost) -> NSObject? {
        guard let key = host.bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              let signature = (item.propertiesDictionary["enclosure"] as? [String: String])?["sparkle:edSignature"],
              SignedUpdateFeed.verify(bytes, signature: signature, publicKey: key) else { return nil }
        return NSObject()
    }

    private static func cloneBundle(_ source: String, to destination: String) -> Bool {
        if clonefile(source, destination, UInt32(CLONE_NOFOLLOW)) == 0 {
            return true
        }
        try? FileManager.default.removeItem(atPath: destination)
        return copyfile(source, destination, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW)) == 0
    }

    private static func extractDelta(descriptor: Int32, downloaded: String, privateDirectory: String, updateDirectory: String, item: SUAppcastItem, host: UpdateHost) -> Result<NSObject, NSError> {
        let fileManager = FileManager.default
        guard let delta = readAll(descriptor) else {
            return .failure(failure(.unarchivingError, "Can't read the downloaded delta"))
        }
        guard let validator = validatedValidator(for: delta, item: item, host: host) else {
            return .failure(failure(.signatureError, "The update archive's signature is not valid"))
        }
        let digest = sha256(delta)
        #if DEBUG
        if let replacement = labReplaceDownloadedDelta {
            _ = try? fileManager.removeItem(atPath: downloaded)
            _ = try? fileManager.copyItem(atPath: replacement, toPath: downloaded)
            labReport?("replaced the downloaded delta after its check")
        }
        #endif
        guard let hostPath = host.bundlePath, let expectedHash = (item.propertiesDictionary["enclosure"] as? [String: String])?[UpdateArchitecture.baseCodeDirectoryHashKey] else {
            return .failure(failure(.unarchivingError, "The delta has no base to apply to"))
        }
        let name = (hostPath as NSString).lastPathComponent
        let sourceDirectory = (privateDirectory as NSString).appendingPathComponent("source")
        let outputDirectory = (privateDirectory as NSString).appendingPathComponent("output")
        for directory in [sourceDirectory, outputDirectory] {
            guard (try? fileManager.createDirectory(atPath: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])) != nil else {
                return .failure(failure(.unarchivingError, "Can't create a private folder for the delta"))
            }
        }
        let clone = (sourceDirectory as NSString).appendingPathComponent(name)
        guard cloneBundle(hostPath, to: clone) else {
            return .failure(failure(.unarchivingError, "Can't copy the installed app"))
        }
        #if DEBUG
        if labTamperClone {
            let resources = (clone as NSString).appendingPathComponent("Contents/Resources/notes.txt")
            _ = try? fileManager.removeItem(atPath: resources)
            _ = symlink("/etc/hosts", resources)
            labReport?("tampered the copy of the installed app")
        }
        #endif
        guard UpdateArchitecture.codeDirectoryHash(URL(fileURLWithPath: clone)) == expectedHash else {
            return .failure(failure(.signatureError, "The installed app doesn't match the delta's base"))
        }
        if let problem = bundleProblem(app: clone, host: host) {
            return .failure(failure(.signatureError, "The copy of the installed app: \(problem)"))
        }
        guard let leftovers = try? fileManager.contentsOfDirectory(atPath: updateDirectory), leftovers.isEmpty, chmod(updateDirectory, 0o700) == 0 else {
            return .failure(failure(.unarchivingError, "The update folder is not empty or can't be made private"))
        }
        if let problem = runDeltaHelper(delta: delta, digest: digest, name: name, sourceDirectory: sourceDirectory, outputDirectory: outputDirectory) {
            return .failure(failure(.unarchivingError, "Applying the delta failed: \(problem)"))
        }
        guard (try? fileManager.contentsOfDirectory(atPath: outputDirectory)) == [name] else {
            return .failure(failure(.unarchivingError, "The delta helper left something other than the patched app"))
        }
        guard rename((outputDirectory as NSString).appendingPathComponent(name), (updateDirectory as NSString).appendingPathComponent(name)) == 0 else {
            return .failure(failure(.unarchivingError, "Can't move the patched app into the update folder"))
        }
        if let problem = verifyExtracted(updateDirectory: updateDirectory, host: host) {
            return .failure(failure(.signatureError, problem))
        }
        return .success(validator)
    }

    private static func deltaHelperPath() -> String? {
        #if DEBUG
        if let labDeltaHelper = labDeltaHelper {
            return labDeltaHelper
        }
        #endif
        return Bundle.main.bundleURL.appendingPathComponent(helperRelativePath).path
    }

    private static func withCStrings<Result>(_ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> Result) -> Result {
        var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
        pointers.append(nil)
        defer {
            for pointer in pointers {
                free(pointer)
            }
        }
        return pointers.withUnsafeBufferPointer { body($0.baseAddress!) }
    }

    private static func runDeltaHelper(delta: Data, digest: String, name: String, sourceDirectory: String, outputDirectory: String) -> String? {
        guard let executable = deltaHelperPath(), access(executable, X_OK) == 0 else {
            return "The delta helper is missing"
        }
        let source = open(sourceDirectory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        let output = open(outputDirectory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        defer {
            if source >= 0 {
                close(source)
            }
            if output >= 0 {
                close(output)
            }
        }
        guard source >= 0, output >= 0 else {
            return "Can't open the delta folders"
        }
        guard let channel = privatePipe() else {
            return "Can't pass the delta to its helper"
        }
        var channelWrite: Int32? = channel.write
        defer {
            if let channelWrite = channelWrite {
                close(channelWrite)
            }
        }
        var inputs = [channel.read, fcntl(source, F_DUPFD_CLOEXEC, 10), fcntl(output, F_DUPFD_CLOEXEC, 10)]
        defer {
            for input in inputs where input >= 0 {
                close(input)
            }
        }
        guard !inputs.contains(where: { $0 < 0 }) else {
            return "Can't pass the delta to its helper"
        }
        var pipeEnds: [Int32] = [-1, -1]
        guard pipe(&pipeEnds) == 0 else {
            return "Can't capture the delta helper's output"
        }
        let pipeRead = pipeEnds[0]
        let pipeWrite = fcntl(pipeEnds[1], F_DUPFD_CLOEXEC, 10)
        close(pipeEnds[1])
        _ = fcntl(pipeRead, F_SETFD, FD_CLOEXEC)
        guard pipeWrite >= 0 else {
            close(pipeRead)
            return "Can't capture the delta helper's output"
        }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer {
            posix_spawn_file_actions_destroy(&actions)
        }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, pipeWrite, 1)
        posix_spawn_file_actions_adddup2(&actions, pipeWrite, 2)
        for (index, input) in inputs.enumerated() {
            posix_spawn_file_actions_adddup2(&actions, input, Int32(3 + index))
        }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawnattr_destroy(&attributes)
        }
        var defaults = sigset_t()
        sigfillset(&defaults)
        var mask = sigset_t()
        sigemptyset(&mask)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &mask)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        var environment: [String] = []
        var timeout = helperTimeout
        #if DEBUG
        environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("TG_DELTA_LAB_") }.map { "\($0.key)=\($0.value)" }
        if let labHelperTimeout = labHelperTimeout {
            timeout = labHelperTimeout
        }
        #endif
        var pid: pid_t = 0
        let spawned = withCStrings([executable, "--apply", digest, name]) { arguments in
            withCStrings(environment) { environment in
                posix_spawn(&pid, executable, &actions, &attributes, arguments, environment)
            }
        }
        close(pipeWrite)
        guard spawned == 0 else {
            close(pipeRead)
            return "Can't start the delta helper: \(String(cString: strerror(spawned)))"
        }
        for input in inputs where input >= 0 {
            close(input)
        }
        inputs = []
        let fed = feed(delta, to: channel.write)
        channelWrite = nil
        let collected = Atomic<Data>(value: Data())
        let drained = DispatchSemaphore(value: 0)
        let limit = helperOutputLimit
        DispatchQueue.global(qos: .utility).async {
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(pipeRead, &buffer, buffer.count)
                if count == 0 || (count < 0 && errno != EINTR) {
                    break
                }
                if count > 0 {
                    _ = collected.modify { data in
                        guard data.count < limit else {
                            return data
                        }
                        var data = data
                        data.append(contentsOf: buffer[0 ..< min(count, limit - data.count)])
                        return data
                    }
                }
            }
            close(pipeRead)
            drained.signal()
        }
        let exited = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            var information = siginfo_t()
            while waitid(P_PID, id_t(pid), &information, WEXITED | WNOWAIT) < 0 && errno == EINTR {
            }
            exited.signal()
        }
        var killed: String?
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            kill(pid, SIGTERM)
            if exited.wait(timeout: .now() + helperTerminationGrace) == .timedOut {
                kill(pid, SIGKILL)
                exited.wait()
                killed = "The delta helper didn't stop and was killed"
            } else {
                killed = "The delta helper timed out"
            }
        }
        var status: Int32 = 0
        var waited: pid_t = -1
        repeat {
            waited = waitpid(pid, &status, 0)
        } while waited < 0 && errno == EINTR
        _ = drained.wait(timeout: .now() + helperTerminationGrace)
        _ = fed.wait(timeout: .now() + helperTerminationGrace)
        let text = String(decoding: collected.with { $0 }, as: UTF8.self)
        let lines = text.split(separator: "\n").map(String.init)
        #if DEBUG
        for line in lines where line.hasPrefix("lab ") {
            labReport?(line)
        }
        #endif
        if let killed = killed {
            return killed
        }
        guard waited == pid else {
            return "Can't wait for the delta helper"
        }
        let exitedNormally = status & 0x7f == 0
        guard exitedNormally, (status >> 8) & 0xff == 0 else {
            let reason = exitedNormally ? "status \((status >> 8) & 0xff)" : "signal \(status & 0x7f)"
            return lines.last(where: { !$0.hasPrefix("lab ") }) ?? reason
        }
        return nil
    }

    static func verifyExtracted(updateDirectory: String, host: UpdateHost) -> String? {
        guard let app = singleApp(in: updateDirectory, host: host) else {
            return "The update must contain exactly one app with this app's bundle identifier"
        }
        guard let version = Bundle(path: app)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String, !version.isEmpty,
              let installedVersion = host.version, !installedVersion.isEmpty,
              SUStandardVersionComparator().compareVersion(installedVersion, toVersion: version) == .orderedAscending else {
            return "The update bundle must be newer than the installed app"
        }
        return bundleProblem(app: app, host: host)
    }

    private static func bundleProblem(app: String, host: UpdateHost) -> String? {
        if let problem = structureProblem(app: app) {
            return problem
        }
        return signingProblem(app: URL(fileURLWithPath: app), host: host)
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else {
            return nil
        }
        defer {
            free(resolved)
        }
        return String(cString: resolved)
    }

    private static func structureProblem(app: String) -> String? {
        var status = stat()
        let contents = (app as NSString).appendingPathComponent("Contents")
        guard lstat(contents, &status) == 0, status.st_mode & S_IFMT == S_IFDIR else {
            return "The update's Contents is not a folder"
        }
        guard let root = realPath(app), let enumerator = FileManager.default.enumerator(atPath: app) else {
            return "Can't read the update"
        }
        for case let relative as String in enumerator {
            let path = (app as NSString).appendingPathComponent(relative)
            guard lstat(path, &status) == 0 else {
                return "Can't read \(relative) in the update"
            }
            switch status.st_mode & S_IFMT {
            case S_IFDIR, S_IFREG:
                continue
            case S_IFLNK:
                guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path), !target.hasPrefix("/") else {
                    return "\(relative) in the update is an absolute symbolic link"
                }
                guard let resolved = realPath(path), resolved.hasPrefix(root + "/") else {
                    return "\(relative) in the update points outside it"
                }
            default:
                return "\(relative) in the update is not a file, folder or symbolic link"
            }
        }
        return nil
    }

    private static func singleApp(in directory: String, host: UpdateHost) -> String? {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directory), entries.count == 1, let name = entries.first, (name as NSString).pathExtension == "app" else {
            return nil
        }
        let path = (directory as NSString).appendingPathComponent(name)
        var status = stat()
        guard lstat(path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR, let identifier = host.bundle.bundleIdentifier, Bundle(path: path)?.bundleIdentifier == identifier else {
            return nil
        }
        return path
    }

    private static func signingPolicy(host: UpdateHost) -> SigningPolicy {
        #if DEBUG
        if let labRequirement = labRequirement {
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString(labRequirement as CFString, [], &requirement) == errSecSuccess, let requirement = requirement else {
                return .unavailable("The lab code signing requirement is invalid")
            }
            return .requirement(requirement)
        }
        #endif
        var hostCode: SecStaticCode?
        var information: CFDictionary?
        guard SecStaticCodeCreateWithPath(host.bundle.bundleURL as CFURL, [], &hostCode) == errSecSuccess, let code = hostCode, SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess, let signing = information as NSDictionary? else {
            return .unavailable("Can't read the installed app's code signature")
        }
        if let certificates = signing[kSecCodeInfoCertificates as String] as? [Any], !certificates.isEmpty {
            var requirement: SecRequirement?
            guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let designated = requirement else {
                return .unavailable("Can't read the installed app's code signing requirement")
            }
            return .requirement(designated)
        }
        let identifier = signing[kSecCodeInfoIdentifier as String]
        let flags = (signing[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        if identifier != nil, flags & SecCodeSignatureFlags.adhoc.rawValue != 0 {
            return .validIfSigned
        }
        if identifier == nil, SecStaticCodeCheckValidityWithErrors(code, [], nil, nil) == errSecCSUnsigned {
            return .validIfSigned
        }
        return .unavailable("The installed app's code signature can't be checked")
    }

    private static func signingProblem(app: URL, host: UpdateHost) -> String? {
        var appCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &appCode) == errSecSuccess, let code = appCode else {
            return "Can't read the update's code signature"
        }
        let flags = SecCSFlags(rawValue: SecCSFlags.RawValue(kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate))
        switch signingPolicy(host: host) {
        case let .requirement(requirement):
            let status = SecStaticCodeCheckValidityWithErrors(code, flags, requirement, nil)
            return status == errSecSuccess ? nil : "The update is not signed like the installed app (\(status))"
        case .validIfSigned:
            let status = SecStaticCodeCheckValidityWithErrors(code, flags, nil, nil)
            return status == errSecSuccess || status == errSecCSUnsigned ? nil : "The update's code signature is not valid (\(status))"
        case let .unavailable(reason):
            return reason
        }
    }
}





enum AppUpdateLoadingState : Equatable {
    case nonInited
    case initializing
    case loading(item:SUAppcastItem, current: Int, total: Int)
    case hasUpdate(SUAppcastItem)
    case readyToInstall(SUAppcastItem)
    case uptodate
    case unarchiving(SUAppcastItem)
    case installing
    case failed(NSError)
}

private let initialState = AppUpdateState(items: [], loadingState: .nonInited)
private let statePromise: ValuePromise<AppUpdateState> = ValuePromise(initialState, ignoreRepeated: true)
private let stateValue = Atomic(value: initialState)

var appUpdateStateSignal: Signal<AppUpdateState, NoError> {
    return statePromise.get()
}

private let updateState:((AppUpdateState)->AppUpdateState) -> Void = { f in
    let state = stateValue.modify(f)
    statePromise.set(state)
    if !state.loadingState.holdsUpdaterSource {
        DispatchQueue.main.async {
            applyPendingUpdaterSource()
        }
    }
}
private let updater = TelegramUpdater()
private let currentDriver = Atomic<ObjectIdentifier?>(value: nil)
private var driver:ExternalUpdateDriver? {
    didSet {
        if oldValue !== driver { oldValue?.abortUpdate() }
        let identifier = driver.map { ObjectIdentifier($0) }
        _ = currentDriver.swap(identifier)
    }
}
private let host = UpdateHost(bundle: Bundle.main)

func updateApplication(sharedContext: SharedAccountContext) {

    
    let state = stateValue.with {$0.loadingState}
    switch state {
    case let .readyToInstall(item):
        cancelStagedUpdate()
        var text: String = "Telegram was updated to \(item.versionTitle.lowercased())"
        text += "\n\n"
        
        text += item.updateText
        
        
        _ = (sharedContext.activeAccountsWithInfo |> take(1) |> mapToSignal { _, accounts -> Signal<Never, NoError> in
            return combineLatest(accounts.map { addAppUpdateText($0.account.postbox, applyText: text) }) |> ignoreValues
        } |> deliverOnMainQueue).start(completed: { 
              driver?.install(withToolAndRelaunch: true)
            
        })
        
    case .installing:
        break
    default:
        resetUpdater()
    }
}


struct AppUpdateState : Equatable {
    let items: [SUAppcastItem]
    let loadingState: AppUpdateLoadingState
    
    fileprivate init(items: [SUAppcastItem], loadingState: AppUpdateLoadingState) {
        self.items = items
        self.loadingState = loadingState
        
    }
    func withUpdatedItems(_ items: [SUAppcastItem]) -> AppUpdateState {
        return AppUpdateState(items: items, loadingState: self.loadingState)
    }
    func withUpdatedLoadingState(_ loadingState: AppUpdateLoadingState) -> AppUpdateState {
        return AppUpdateState(items: self.items, loadingState: loadingState)
    }
}

private let _id_update_app: InputDataIdentifier = InputDataIdentifier("_id_update_app")
private let _id_initializing: InputDataIdentifier = InputDataIdentifier("_id_initializing")
private let _id_downloading: InputDataIdentifier = InputDataIdentifier("_id_downloading")
private let _id_download_update: InputDataIdentifier = InputDataIdentifier("_id_download_update")
private let _id_install_update: InputDataIdentifier = InputDataIdentifier("_id_install_update")
private let _id_check_for_updates: InputDataIdentifier = InputDataIdentifier("_id_check_for_updates")
private let _id_unarchiving: InputDataIdentifier = InputDataIdentifier("_id_unarchiving")

private func appUpdateEntries(state: AppUpdateState) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    
    var sectionId: Int32 = 0
    var index: Int32 = 0
    
    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    var currentItem: SUAppcastItem?
    
    switch state.loadingState {
    case let .failed(error):
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_check_for_updates, data: InputDataGeneralData(name: strings().appUpdateCheckForUpdates, color: theme.colors.accent, icon: nil, type: .none, viewType: .singleItem, action: nil)))
        index += 1
        
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(error.localizedDescription), data: InputDataGeneralTextData(color: theme.colors.redUI, detectBold: false, viewType: .textBottomItem)))
        index += 1
        
    case let .hasUpdate(item):
        
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_download_update, data: InputDataGeneralData(name: strings().appUpdateDownloadUpdate, color: theme.colors.accent, icon: nil, type: .none, viewType: .singleItem, action: nil)))
        index += 1
        
        currentItem = item
    case .initializing, .nonInited:
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_initializing, data: InputDataGeneralData(name: strings().appUpdateRetrievingInfo, color: theme.colors.grayText, icon: nil, type: .none, viewType: .singleItem, action: nil)))
        index += 1
    case let .loading(item, current, total):
        
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_downloading, data: InputDataGeneralData(name: "\(strings().appUpdateDownloading)  \(String.prettySized(with: current, forceDecimal: true) + " / " + String.prettySized(with: total))", color: theme.colors.grayText, icon: nil, type: .none, viewType: .singleItem, action: nil)))
        index += 1
        
        currentItem = item
    case .uptodate:
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_check_for_updates, data: InputDataGeneralData(name: strings().appUpdateCheckForUpdates, color: theme.colors.accent, icon: nil, type: .none, viewType: .singleItem, action: nil)))
        index += 1
        
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().appUpdateUptodate), data: InputDataGeneralTextData(detectBold: false, viewType: .textBottomItem)))
        index += 1
    case let .unarchiving(item):
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_unarchiving, data: InputDataGeneralData(name: strings().appUpdateUnarchiving, color: theme.colors.grayText, icon: nil, type: .none, viewType: .singleItem, action: nil)))
        index += 1
        
        currentItem = item
    case let .readyToInstall(item):
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_install_update, data: InputDataGeneralData(name: strings().updateUpdateTelegram, color: theme.colors.accent, icon: nil, type: .none, viewType: .singleItem, action: nil)))
        index += 1
        
        currentItem = item
    case .installing:
        break
    }
    
    
    if let item = currentItem {
        
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().appUpdateNewestAvailable), data: InputDataGeneralTextData(detectBold: false, viewType: .textTopItem)))
        index += 1
        
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
    
        let text = "**" + item.versionTitle + "**" + "\n" + item.updateText
        entries.append(InputDataEntry.custom(sectionId: sectionId, index: index, value: .none, identifier: InputDataIdentifier(item.fileURL?.path ?? item.versionString), equatable: nil, comparable: nil, item: { initialSize, stableId in
            return GeneralTextRowItem(initialSize, stableId: stableId, text: text, textColor: theme.colors.listGrayText, fontSize: 13, isTextSelectable: true, viewType: .textTopItem)
        }))
        index += 1
    }
    
    
    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    
    return entries
}



func AppUpdateViewController() -> InputDataController {
    
    let signal: Signal<InputDataSignalValue, NoError> = statePromise.get() |> deliverOnResourceQueue |> map { value in
        return appUpdateEntries(state: value)
    } |> map { InputDataSignalValue(entries: $0) }
    

    return InputDataController(dataSignal: signal, title: strings().appUpdateTitle, validateData: { data in
        
        if let _ = data[_id_download_update] {
            driver?.downloadUpdate()
        }
        if let _ = data[_id_check_for_updates] {
            resetUpdater()
        }
        if let _ = data[_id_install_update] {
            driver?.install(withToolAndRelaunch: true)
        }
        
        return .none
    }, afterDisappear: {

    }, hasDone: false, identifier: "app_update").analytics(.settingsAppUpdate)
    
    
}

#if HARNESS
private let updates_channel_xml = "lkqweflkqwe"
#elseif STABLE
private let updates_channel_xml = "macos_stable_updates_xml"
#else
private let updates_channel_xml = "macos_beta_updates_xml"
#endif


private final class InternalUpdateDriver: ExternalUpdateDriver {
    private final class OwnedArchive: NSObject {
        let url: URL

        init(path: String) {
            url = URL(fileURLWithPath: path)
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(removeExport), name: NSApplication.willTerminateNotification, object: nil)
        }

        @objc private func removeExport() {
            try? FileManager.default.removeItem(at: url)
            let directory = url.deletingLastPathComponent()
            if directory.lastPathComponent.hasPrefix("tg-update-") {
                try? FileManager.default.removeItem(at: directory)
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
            removeExport()
        }
    }

    private var archiveGeneration = UUID()

    private let context: AccountContext
    private let feedDisposable = MetaDisposable()
    private let archiveDisposable = MetaDisposable()

    init(updater: TelegramUpdater, context: AccountContext) {
        self.context = context
        super.init(updater: updater)
    }

    deinit {
        feedDisposable.dispose()
        archiveDisposable.dispose()
    }

    override func checkForUpdates(at url: URL!, host: UpdateHost!, domain: String!) {
        guard let generation = prepareFeed(at: url, host: host, domain: nil) else { return }
        let signal = requestUpdatesXml(account: context.account, source: updates_channel_xml) |> deliverOnMainQueue |> timeout(20.0, queue: .mainQueue(), alternate: .fail(.xmlLoad))
        feedDisposable.set(signal.start(next: { [weak self] data in
            self?.receiveFeed(data, generation: generation)
        }, error: { [weak self] _ in
            self?.failFeed(UpdateArchive.failure(.downloadError, strings().appUpdateErrorFailedUpdating), generation: generation)
        }))
    }

    override func fetchArchive(_ item: SUAppcastItem, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let internalUrl = item.internalUrl else {
            completion(.failure(UpdateArchive.failure(.downloadError, strings().appUpdateErrorNoInternal)))
            return
        }
        let url = inApp(for: internalUrl as NSString, context: context, peerId: nil, openInfo: { _, _, _, _ in }, hashtag: nil, command: nil, applyProxy: nil, confirm: false)
        guard case let .followResolvedName(_, username, messageId, _, context, _, _) = url, let messageId = messageId else {
            completion(.failure(UpdateArchive.failure(.downloadError, strings().appUpdateErrorWrongInternal)))
            return
        }
        let generation = UUID()
        archiveGeneration = generation
        archiveDisposable.set(downloadAppUpdate(account: context.account, source: username, messageId: messageId).start(next: { [weak self] result in
            let export: OwnedArchive?
            if case let .finished(path) = result { export = OwnedArchive(path: path) }
            else { export = nil }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.archiveGeneration == generation else { return }
                switch result {
                case let .started(total):
                    self.showDownloadDidReceiveExpectedContentLength(UInt64(max(0, total)))
                case let .progress(current, total):
                    self.updateSharedState { $0.withUpdatedLoadingState(.loading(item: item, current: Int(current), total: Int(total))) }
                case .finished:
                    self.archiveGeneration = UUID()
                    completion(Result { try self.storeArchive(export!.url, item: item, move: true) })
                }
            }
        }, error: { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.archiveGeneration == generation else { return }
                self.archiveGeneration = UUID()
                completion(.failure(UpdateArchive.failure(.downloadError, strings().appUpdateErrorFailedDownload)))
            }
        }))
    }

    override func abortUpdate() {
        archiveGeneration = UUID()
        feedDisposable.set(nil)
        archiveDisposable.set(nil)
        super.abortUpdate()
    }
}

private class ExternalUpdateDriver: NSObject, SPUUpdaterDelegate, SPUUserDriver {
    fileprivate var stagedOver: SUAppcastItem?
    fileprivate var feedDomain: String?
    fileprivate var feedURL: URL?
    fileprivate var feedHost: UpdateHost?
    fileprivate var archVariants: [String: String] = [:]
    fileprivate var updateItem: SUAppcastItem!
    fileprivate var downloadPath: String?
    private var modernUpdater: SPUUpdater?
    private let settings: TelegramUpdater
    private var feedTask: UpdateFeedDownload?
    private var feedGeneration = UUID()
    private var workDirectory: URL?
    private var localFeed: URL?
    private var localArchive: URL?
    private var hostFacts = UpdateArchitecture.HostFacts.unknown
    private var cancelDownload: (() -> Void)?
    private var installReply: ((SPUUserUpdateChoice) -> Void)?
    private var retryTermination: (() -> Void)?
    private var received: UInt64 = 0
    private var expected: UInt64 = 0
    private var aborted = false
    private var selectedDelta = false
    private var installHandoffReceived = false
    private var terminationCompletion: (() -> Void)?
    private var terminationTimeout: DispatchWorkItem?

    init(updater: TelegramUpdater) {
        settings = updater
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(removeWorkDirectory), name: NSApplication.willTerminateNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        terminationTimeout?.cancel()
        feedTask?.cancel()
        removeWorkDirectory()
    }

    @objc private func removeWorkDirectory() {
        if let directory = workDirectory {
            try? FileManager.default.removeItem(at: directory)
        }
        workDirectory = nil
        localArchive = nil
        localFeed = nil
    }

    fileprivate var isStaging: Bool { stagedOver != nil }
    fileprivate var isCurrentDriver: Bool { currentDriver.with { $0 } == ObjectIdentifier(self) }

    fileprivate func updateSharedState(_ f: (AppUpdateState) -> AppUpdateState) {
        if isCurrentDriver { updateState(f) }
    }

    fileprivate func prepareFeed(at url: URL, host: UpdateHost, domain: String?) -> UUID? {
        guard modernUpdater?.sessionInProgress != true else { return nil }
        feedTask?.cancel()
        feedTask = nil
        feedGeneration = UUID()
        aborted = false
        installHandoffReceived = false
        retryTermination = nil
        feedURL = url
        feedHost = host
        feedDomain = domain
        updateSharedState { $0.withUpdatedLoadingState(.initializing) }
        return feedGeneration
    }

    fileprivate func receiveFeed(_ data: Data, generation: UUID) {
        guard generation == feedGeneration, let host = feedHost else { return }
        let key = host.bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? SignedUpdateFeed.publicKey
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let content = SignedUpdateFeed.content(data, publicKey: key)
            let verified = content != nil
            let parsed = content.flatMap { UpdateAppcast.parse($0, hostVersion: host.version ?? "0") }
            let facts = parsed.map { UpdateArchitecture.needsHostFacts($0) ? UpdateArchitecture.hostFacts(bundleURL: host.bundle.bundleURL) : .unknown } ?? .unknown
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.feedGeneration == generation, !self.aborted else { return }
                self.feedGeneration = UUID()
                self.feedTask = nil
                guard verified else {
                    self.abortUpdateWithError(UpdateArchive.failure(.signatureError, "The update feed signature is not valid"))
                    return
                }
                guard let parsed = parsed else {
                    self.abortUpdateWithError(UpdateArchive.failure(.appcastParseError, "An error occurred while parsing the signed update feed"))
                    return
                }
                if let ready = self.stagedOver {
                    guard UpdateAppcast.hasNewerUpdate(in: parsed, than: ready.versionString) else {
                        dropStagedUpdate(self, failed: false)
                        return
                    }
                }
                self.hostFacts = facts
                do {
                    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tg-updater", isDirectory: true)
                    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                    if let previous = self.workDirectory { try? FileManager.default.removeItem(at: previous) }
                    self.localArchive = nil
                    self.workDirectory = directory
                    let feed = directory.appendingPathComponent("versions.xml")
                    try data.write(to: feed, options: .atomic)
                    self.localFeed = feed
                    let updater = SPUUpdater(hostBundle: host.bundle, applicationBundle: host.bundle, userDriver: self, delegate: self)
                    guard let factory = UpdateAppcast.factory, let identifier = host.bundle.bundleIdentifier else {
                        throw UpdateArchive.failure(.installationError, "The update installer adapter is unavailable")
                    }
                    factory.configureUpdater(updater, identifier: identifier)
                    self.modernUpdater = updater
                    try updater.start()
                    _ = updater.clearFeedURLFromUserDefaults()
                    updater.automaticallyChecksForUpdates = false
                    updater.automaticallyDownloadsUpdates = false
                    updater.checkForUpdates()
                } catch {
                    self.abortUpdateWithError(error)
                }
            }
        }
    }

    fileprivate func failFeed(_ error: Error, generation: UUID) {
        if generation == feedGeneration { abortUpdateWithError(error) }
    }

    func checkForUpdates(at url: URL!, host: UpdateHost!, domain: String!) {
        guard let url = url, let host = host, let generation = prepareFeed(at: url, host: host, domain: domain) else { return }
        if url.isFileURL {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let result = Result { try UpdateFeedDownload.read(url) }
                DispatchQueue.main.async { [weak self] in
                    switch result {
                    case let .success(data): self?.receiveFeed(data, generation: generation)
                    case let .failure(error): self?.failFeed(error, generation: generation)
                    }
                }
            }
        } else {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            request.setValue("application/rss+xml,*/*;q=0.1", forHTTPHeaderField: "Accept")
            feedTask = UpdateFeedDownload(request: request) { [weak self] result in
                switch result {
                case let .success(data): self?.receiveFeed(data, generation: generation)
                case let .failure(error): self?.failFeed(error, generation: generation)
                }
            }
        }
    }

    func bestValidUpdate(in appcast: SUAppcast, for updater: SPUUpdater) -> SUAppcastItem? {
        let valid = appcast.items.filter(UpdateAppcast.eligible)
        guard let best = valid.max(by: { SUStandardVersionComparator().compareVersion($0.versionString, toVersion: $1.versionString) == .orderedAscending }), isItemNewer(best) else {
            return SUAppcastItem.empty()
        }
        let (items, variants) = UpdateArchitecture.items([best], domain: feedDomain, installedVersion: feedHost?.version, facts: hostFacts)
        archVariants = variants
        guard let full = items.first else { return SUAppcastItem.empty() }
        UpdateArchitecture.forgetFallbacks(olderThan: full.versionString)
        updateSharedState { $0.withUpdatedItems(items) }
        if let delta = full.deltaUpdates?[feedHost?.version ?? ""] {
            selectedDelta = true
            var properties = full.propertiesDictionary
            var enclosure = delta.propertiesDictionary["enclosure"] as? [String: String] ?? [:]
            enclosure.removeValue(forKey: "sparkle:deltaFrom")
            properties["enclosure"] = enclosure
            properties.removeValue(forKey: "sparkle:deltas")
            return UpdateAppcast.item(properties)
        }
        selectedDelta = false
        return full.withoutNativeDeltas()
    }

    func isItemNewer(_ item: SUAppcastItem) -> Bool {
        let current = stagedOver?.versionString ?? feedHost?.version ?? "0"
        return SUStandardVersionComparator().compareVersion(current, toVersion: item.versionString) == .orderedAscending
    }

    func feedURLString(for updater: SPUUpdater) -> String? { localFeed?.absoluteString }
    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }
    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool { false }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        if let localArchive = localArchive {
            request.url = localArchive
        } else if let domain = feedDomain, let environment = item.environment, let fileName = item.fileName {
            request.url = URL(string: "https://\(domain)/\(environment)/\(fileName)")
        }
    }

    func fetchArchive(_ item: SUAppcastItem, completion: @escaping (Result<URL, Error>) -> Void) {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if let path = environment["TG_UPDATE_ARCH_LAB_ARCHIVE"] ?? environment["TG_UPDATE_ARCH_LAB_ARCHIVE_ROOT"].map({ ($0 as NSString).appendingPathComponent(item.fileURL!.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) }) {
            completion(Result { try storeArchive(URL(fileURLWithPath: path), item: item) })
            return
        }
        #endif
        completion(.success(item.fileURL!))
    }

    func storeArchive(_ source: URL, item: SUAppcastItem, move: Bool = false) throws -> URL {
        guard let directory = workDirectory else { throw UpdateArchive.failure(.downloadError, "No update directory") }
        let target = directory.appendingPathComponent(UpdateArchitecture.archiveName(item) ?? "Telegram.app.zip")
        if move { try FileManager.default.moveItem(at: source, to: target) }
        else { try FileManager.default.copyItem(at: source, to: target) }
        return target
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { cancelDownload = cancellation }
    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        updateItem = appcastItem
        if state.stage == .notDownloaded {
            fetchArchive(appcastItem) { [weak self] result in
                guard let self = self, !self.aborted else { reply(.dismiss); return }
                switch result {
                case let .success(url):
                    if url.isFileURL { self.localArchive = url }
                    reply(.install)
                case let .failure(error):
                    reply(.dismiss)
                    self.abortUpdateWithError(error)
                }
            }
        } else if state.stage == .downloaded {
            reply(.install)
        } else {
            showReady(toInstallAndRelaunch: reply)
        }
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        if isStaging { dropStagedUpdate(self, failed: false) }
        else { updateSharedState { $0.withUpdatedLoadingState(.uptodate) } }
    }
    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancelDownload = cancellation
        received = 0
        expected = updateItem.contentLength
        publishProgress()
    }
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) { expected = length; publishProgress() }
    func showDownloadDidReceiveData(ofLength length: UInt64) { received += length; publishProgress() }
    private func publishProgress() {
        guard localArchive == nil, let item = updateItem else { return }
        updateSharedState { $0.withUpdatedLoadingState(.loading(item: item, current: Int(received), total: Int(expected))) }
    }
    func showDownloadDidStartExtractingUpdate() {
        removeWorkDirectory()
        cancelDownload = nil
        updateSharedState { $0.withUpdatedLoadingState(.unarchiving(self.updateItem)) }
    }
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        #if DEBUG
        if let output = ProcessInfo.processInfo.environment["TG_UPDATE_ARCH_LAB"], let report = try? String(contentsOfFile: output), let root = report.components(separatedBy: "\n").last(where: { $0.hasPrefix("extraction-root ") }) {
            downloadPath = (String(root.dropFirst("extraction-root ".count)) as NSString).appendingPathComponent("archive.zip")
        }
        #endif
        installReply = reply
        if isStaging { promoteStagedUpdate(self) }
        else { updateSharedState { $0.withUpdatedLoadingState(.readyToInstall(self.updateItem)) } }
    }
    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        #if DEBUG
        UpdateArchive.labReport?("installer-started")
        #endif
        installHandoffReceived = true
        completeTermination()
        retryTermination = terminated ? nil : retryTerminatingApplication
        updateSharedState { $0.withUpdatedLoadingState(.installing) }
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        #if DEBUG
        UpdateArchive.labReport?("installation-finished")
        #endif
    }
    func showUpdateInFocus() {}
    func dismissUpdateInstallation() {}
    func downloadUpdate() { modernUpdater?.checkForUpdates() }
    func install(withToolAndRelaunch relaunch: Bool, displayingUserInterface: Bool = true) {
        if isCurrentDriver { cancelStagedUpdate() }
        if let updater = modernUpdater { UpdateAppcast.factory?.setRelaunch(relaunch, forUpdater: updater) }
        if let reply = installReply {
            installReply = nil
            installHandoffReceived = false
            updateSharedState { $0.withUpdatedLoadingState(.installing) }
            reply(.install)
        } else { retryTermination?() }
    }
    func installAtTermination(completion: @escaping () -> Void) -> Bool {
        guard !installHandoffReceived else { return false }
        if terminationCompletion != nil { return true }
        terminationCompletion = completion
        let timeout = DispatchWorkItem { [weak self] in
            self?.abortUpdateWithError(UpdateArchive.failure(.installationError, "The update installer did not acknowledge installation"))
        }
        terminationTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timeout)
        if installReply != nil { install(withToolAndRelaunch: false) }
        return true
    }
    private func completeTermination() {
        terminationTimeout?.cancel()
        terminationTimeout = nil
        let completion = terminationCompletion
        terminationCompletion = nil
        if let completion = completion { DispatchQueue.main.async(execute: completion) }
    }
    func cleanUpDownload() { abortUpdate() }
    func abortUpdate() {
        completeTermination()
        aborted = true
        feedGeneration = UUID()
        feedTask?.cancel()
        feedTask = nil
        let cancel = cancelDownload
        cancelDownload = nil
        cancel?()
        let reply = installReply
        installReply = nil
        reply?(.skip)
        modernUpdater = nil
        removeWorkDirectory()
    }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        guard updater === modernUpdater else { return }
        if !aborted, (error as NSError).code != Int(SUError.noUpdateError.rawValue) { abortUpdateWithError(error) }
    }
    func abortUpdateWithError(_ error: Error) {
        guard !aborted else { return }
        installHandoffReceived = true
        #if DEBUG
        if updateItem != nil { UpdateArchive.labReport?("rejected \(selectedDelta ? "delta" : "archive"): \(error.localizedDescription)") }
        #endif
        let version = updateItem?.versionString
        abortUpdate()
        if let version = version, UpdateArchitecture.retriesWithUniversal(error) {
            let fallback: UpdateArchitecture.Fallback = selectedDelta ? .fullArchive : archVariants[version] == UpdateArchitecture.arm64XzVariant ? .plainArchive : .universal
            if (selectedDelta || archVariants[version] != nil), UpdateArchitecture.fallBack(version: version, to: fallback), !isStaging, let url = feedURL, let host = feedHost {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.isCurrentDriver else { return }
                    self.modernUpdater = nil
                    self.checkForUpdates(at: url, host: host, domain: self.feedDomain)
                }
                return
            }
        }
        if isStaging { dropStagedUpdate(self, failed: true) }
        else {
            updateSharedState { $0.withUpdatedLoadingState(.failed(error as NSError)) }
            if isCurrentDriver { trySwitchUpdaterBetweenSources() }
        }
    }
}


private let disposable = MetaDisposable()

func setAppUpdaterBaseDomain(_ domain: String?) {
    guard updateChannelEnabled else {
        updater.domain = nil
        updater.host = nil
        return
    }
    updater.domain = domain
    if let domain = domain {
        updater.host = URL(string: domain)?.host
    } else {
        updater.host = nil
    }
}


func crashRecoveryUpdater() -> CrashRecoveryUpdater {
    let state: Signal<CrashRecoveryUpdateState, NoError> = appUpdateStateSignal |> map { state in
        switch state.loadingState {
        case .nonInited, .initializing:
            return .checking
        case let .loading(item, current, total):
            return .downloading(version: item.displayVersionString ?? "", current: current, total: total)
        case let .hasUpdate(item):
            return .downloading(version: item.displayVersionString ?? "", current: 0, total: Int(item.contentLength))
        case let .unarchiving(item):
            return .preparing(version: item.displayVersionString ?? "")
        case let .readyToInstall(item):
            return .readyToInstall(version: item.displayVersionString ?? "")
        case .installing:
            return .installing
        case .uptodate:
            return .upToDate
        case .failed:
            return .failed
        }
    }
    return CrashRecoveryUpdater(state: state, check: {
        updater_resetWithUpdaterSource(.external(context: nil))
    }, install: {
        if case .readyToInstall = stateValue.with({ $0.loadingState }) {
            driver?.install(withToolAndRelaunch: true)
        }
    })
}

@discardableResult
func updateAppIfNeeded(completion: @escaping () -> Void = {}) -> Bool {
    switch stateValue.with({ $0.loadingState }) {
    case .readyToInstall, .installing:
        return driver?.installAtTermination(completion: completion) ?? false
    default:
        return false
    }
}


enum UpdaterSource : Equatable {
    static func == (lhs: UpdaterSource, rhs: UpdaterSource) -> Bool {
        switch lhs {
        case let .external(lhsContext):
            if case let .external(rhsContext) = rhs {
                return lhsContext === rhsContext
            } else {
                return false
            }
        case let .internal(lhsContext):
            if case let .internal(rhsContext) = rhs {
                return lhsContext === rhsContext
            } else {
                return false
            }
        }
    }
    
    case external(context: AccountContext?)
    case `internal`(context: AccountContext)
}


private var updateFeedURL: URL {
    return URL(string: Bundle.main.infoDictionary!["SUFeedURL"] as! String)!
}

private var updateChannelEnabled: Bool {
    return Bundle.main.object(forInfoDictionaryKey: "TelegramDisableUpdateChannel") as? Bool != true
}

private func makeUpdateDriver(_ source: UpdaterSource) -> ExternalUpdateDriver {
    guard updateChannelEnabled else {
        return ExternalUpdateDriver(updater: updater)
    }
    switch source {
    case .external:
        return ExternalUpdateDriver(updater: updater)
    case let .internal(context):
        return InternalUpdateDriver(updater: updater, context: context)
    }
}

private var stagedDriver: ExternalUpdateDriver?
private var stagedStartedAt: CFAbsoluteTime = 0
private let stagedUpdateTimeout: CFAbsoluteTime = 60 * 60

private func stageNewerUpdate() {
    guard case let .readyToInstall(item) = stateValue.with({ $0.loadingState }), let source = updaterSource else {
        return
    }
    if stagedDriver != nil {
        if CFAbsoluteTimeGetCurrent() - stagedStartedAt < stagedUpdateTimeout {
            return
        }
        cancelStagedUpdate()
    }
    if let downloadPath = driver?.downloadPath {
        let downloadDirectory = ((downloadPath as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: downloadDirectory)
    }
    let staged = makeUpdateDriver(source)
    staged.stagedOver = item
    stagedDriver = staged
    stagedStartedAt = CFAbsoluteTimeGetCurrent()
    staged.checkForUpdates(at: updateFeedURL, host: host, domain: updater.host)
}

private func promoteStagedUpdate(_ staged: ExternalUpdateDriver) {
    guard stagedDriver === staged, case .readyToInstall = stateValue.with({ $0.loadingState }) else {
        if stagedDriver === staged {
            stagedDriver = nil
        }
        staged.cleanUpDownload()
        return
    }
    let previous = driver
    stagedDriver = nil
    staged.stagedOver = nil
    driver = staged
    updateState {
        $0.withUpdatedLoadingState(.readyToInstall(staged.updateItem))
    }
    previous?.cleanUpDownload()
    removeUnusedUpdateDownloads(keeping: staged)
}

private func removeUnusedUpdateDownloads(keeping ready: ExternalUpdateDriver) {
    guard let bundleIdentifier = Bundle.main.bundleIdentifier, let cachesURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first, let downloadPath = ready.downloadPath else {
        return
    }
    let root = cachesURL.appendingPathComponent(bundleIdentifier).appendingPathComponent("org.sparkle-project.Sparkle").appendingPathComponent("PersistentDownloads").standardizedFileURL.path
    let readyComponents = (downloadPath as NSString).standardizingPath.components(separatedBy: "/")
    let rootComponents = root.components(separatedBy: "/")
    guard readyComponents.count > rootComponents.count, Array(readyComponents.prefix(rootComponents.count)) == rootComponents else {
        return
    }
    let readyDirectory = readyComponents[rootComponents.count]
    resourcesQueue.async {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        for name in names where name != readyDirectory {
            try? FileManager.default.removeItem(atPath: (root as NSString).appendingPathComponent(name))
        }
    }
}

private func dropStagedUpdate(_ staged: ExternalUpdateDriver, failed: Bool) {
    guard stagedDriver === staged else {
        return
    }
    stagedDriver = nil
    staged.abortUpdate()
    if failed, let source = updaterSource, let alternate = alternateUpdaterSource(source) {
        updaterSource = alternate
    }
}

private func cancelStagedUpdate() {
    guard let staged = stagedDriver else {
        return
    }
    stagedDriver = nil
    staged.abortUpdate()
}

private func resetUpdater() {
    
    #if !GITHUB
        let update:()->Void = {
            let state = stateValue.with { $0.loadingState }
            switch state {
            case .readyToInstall:
                stageNewerUpdate()
            case .installing, .unarchiving, .loading:
                break
            default:
                driver?.checkForUpdates(at: updateFeedURL, host: host, domain: updater.host)
            }
        }
    
    
        let signal: Signal<Never, NoError> = Signal { subscriber in
            update()
            subscriber.putCompletion()
            return EmptyDisposable
            } |> delay(20 * 60, queue: .mainQueue()) |> restart
        disposable.set(signal.start())
    
        update()
    #endif
    
   
}

private var updaterSource: UpdaterSource? = nil
private var pendingUpdaterSource: (source: UpdaterSource, force: Bool)?

private extension AppUpdateLoadingState {
    var holdsUpdaterSource: Bool {
        switch self {
        case .loading, .unarchiving, .installing:
            return true
        default:
            return false
        }
    }
}

private func applyPendingUpdaterSource() {
    guard !stateValue.with({ $0.loadingState.holdsUpdaterSource }), let pending = pendingUpdaterSource else {
        return
    }
    updater_resetWithUpdaterSource(pending.source, force: pending.force)
}

func updater_resetWithUpdaterSource(_ source: UpdaterSource, force: Bool = true) {
    #if DEBUG
    guard ProcessInfo.processInfo.environment["TG_DEBUG_UPDATES"] == "1" else {
        return
    }
    #endif
    #if HARNESS
    guard case let .internal(context) = source.harnessSource else {
        return
    }
    let source: UpdaterSource = .internal(context: context)
    #endif
    let state = stateValue.with { $0 }
    if state.loadingState.holdsUpdaterSource {
        pendingUpdaterSource = (source, force || pendingUpdaterSource?.force == true)
        return
    }
    pendingUpdaterSource = nil
    switch state.loadingState {
    case .readyToInstall:
        updaterSource = source
        if force {
            resetUpdater()
        }
        return
    default:
        break
    }
    let sourceChanged = updaterSource != source
    if sourceChanged {
        updaterSource = source
        driver = makeUpdateDriver(source)
    }
    if force {
        if sourceChanged || state.loadingState != .initializing {
            updateState {
                $0.withUpdatedLoadingState(.initializing)
            }
            resetUpdater()
        }
    }
}


#if HARNESS
private extension UpdaterSource {
    var harnessSource: UpdaterSource? {
        switch self {
        case let .external(context):
            return context.map { .internal(context: $0) }
        case .internal:
            return self
        }
    }
}
#endif

private func alternateUpdaterSource(_ source: UpdaterSource) -> UpdaterSource? {
    guard updateChannelEnabled else {
        return nil
    }
    #if HARNESS
    return nil
    #else
    switch source {
    case let .external(context):
        #if STABLE || DEBUG || BETA
        if let context = context {
            return .internal(context: context)
        }
        #endif
        return nil
    case let .internal(context):
        return .external(context: context)
    }
    #endif
}

private func trySwitchUpdaterBetweenSources() {
    guard pendingUpdaterSource == nil else {
        return
    }
    if let source = updaterSource, let alternate = alternateUpdaterSource(source) {
        switch alternate {
        case .internal:
            updater_resetWithUpdaterSource(alternate, force: true)
        case .external:
            updater_resetWithUpdaterSource(alternate, force: false)
        }
    }
}

#if DEBUG
enum UpdateArchitectureLab {
    fileprivate static var channelDriverFactory: ((TelegramUpdater) -> ExternalUpdateDriver?)?

    static func runIfRequested() -> Bool {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["TG_UPDATE_ARCH_LAB"], let feed = environment["TG_UPDATE_ARCH_LAB_FEED"].flatMap({ URL(string: $0) }), let hostPath = environment["TG_UPDATE_ARCH_LAB_HOST"], let hostBundle = Bundle(path: hostPath) else {
            return false
        }
        SignedUpdateFeed.labPublicKey = environment["TG_UPDATE_ARCH_LAB_FEED_PUBLIC_KEY"]
        UpdateArchitecture.labOverride = environment["TG_UPDATE_ARCH_LAB_ARCH"]
        UpdateArchitecture.labKeepsUniversal = environment["TG_UPDATE_ARCH_LAB_LEGACY"] == "1"
        if let system = environment["TG_UPDATE_ARCH_LAB_OS"] {
            let parts = system.split(separator: ".").compactMap { Int($0) }
            UpdateArchitecture.labSystemVersion = OperatingSystemVersion(majorVersion: parts.first ?? 0, minorVersion: parts.count > 1 ? parts[1] : 0, patchVersion: 0)
        }
        UpdateArchive.labRequirement = environment["TG_UPDATE_ARCH_LAB_REQUIREMENT"]
        if let arm64Xz = environment["TG_UPDATE_ARCH_LAB_ARM64XZ"] {
            UpdateArchitecture.labArm64Xz = arm64Xz == "1"
        }
        UpdateArchitecture.labProbeTool = environment["TG_UPDATE_ARCH_LAB_PROBE_TOOL"]
        UpdateArchive.labDeltaHelper = environment["TG_UPDATE_ARCH_LAB_DELTA_HELPER"]
        UpdateArchive.labHelperTimeout = environment["TG_UPDATE_ARCH_LAB_HELPER_TIMEOUT"].flatMap { TimeInterval($0) }
        UpdateArchive.labReplaceDownloadedDelta = environment["TG_UPDATE_ARCH_LAB_REPLACE_DELTA"]
        UpdateArchive.labTamperClone = environment["TG_UPDATE_ARCH_LAB_TAMPER_CLONE"] == "1"
        if environment["TG_UPDATE_ARCH_LAB_TRANSLATED"] == "1" {
            UpdateArchitecture.labTranslated = true
        }
        if environment["TG_UPDATE_ARCH_LAB_KEEP"] != "1" {
            UpdateArchitecture.labResetUniversalOnly()
        }
        let selectOnly = environment["TG_UPDATE_ARCH_LAB_MODE"] == "select"
        let installAtQuit = environment["TG_UPDATE_ARCH_LAB_MODE"] == "quit"
        let holdUntilQuit = environment["TG_UPDATE_ARCH_LAB_MODE"] == "hold-quit"
        let relaunch = environment["TG_UPDATE_ARCH_LAB_RELAUNCH"] == "1"
        let stageFeed = environment["TG_UPDATE_ARCH_LAB_STAGE_FEED"].flatMap({ URL(string: $0) })
        var staging = false
        let tamper = environment["TG_UPDATE_ARCH_LAB_TAMPER"]
        var tampered = false
        let universalOnly: () -> String = {
            return UpdateArchitecture.universalFallbackVersions.with { $0 }.sorted().joined(separator: ",")
        }
        let report: (String) -> Void = { line in
            let previous = (try? String(contentsOfFile: output, encoding: .utf8)) ?? ""
            try? (previous + line + "\n").write(toFile: output, atomically: true, encoding: .utf8)
            if line == "installation-finished" { DispatchQueue.main.async { exit(0) } }
        }
        UpdateArchive.labReport = report
        report("adapter production")
        report("runtime \(Bundle(for: SUAppcastItem.self).object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")")
        report("architecture \(UpdateArchitecture.current) translated \(UpdateArchitecture.isTranslated) legacy \(UpdateArchitecture.labKeepsUniversal) universal-only [\(universalOnly())] xz \(UpdateArchitecture.extractsXzArchives)")

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let labHost = UpdateHost(bundle: hostBundle)
        let labDriver = channelDriverFactory.flatMap({ $0(updater) }) ?? ExternalUpdateDriver(updater: updater)
        driver = labDriver
        func waitForQuit() {
            if let path = environment["TG_UPDATE_ARCH_LAB_QUIT_FILE"], FileManager.default.fileExists(atPath: path) {
                report("quitting with ready update")
                if !updateAppIfNeeded(completion: { exit(0) }) { exit(0) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: waitForQuit)
        }
        func waitForStagedResult() {
            guard driver === labDriver else {
                return
            }
            if stagedDriver == nil {
                guard case let .readyToInstall(item) = stateValue.with({ $0.loadingState }) else {
                    report("failed to preserve ready update")
                    exit(4)
                }
                report("staged check finished; keeping ready \(item.versionString ?? "-")")
                labDriver.install(withToolAndRelaunch: relaunch, displayingUserInterface: false)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: waitForStagedResult)
        }
        var reportedItems = false
        var installing = 0
        var loadingFile: String?
        let observer = appUpdateStateSignal.start(next: { state in
            if !reportedItems && !state.items.isEmpty {
                reportedItems = true
                for item in state.items {
                    report("item \(item.versionString ?? "") \(item.fileURL?.absoluteString ?? "-") length \(item.contentLength) internal \(item.internalUrl ?? "-")")
                }
                if selectOnly {
                    report("universal-only [\(universalOnly())]")
                    exit(0)
                }
            }
            switch state.loadingState {
            case .initializing where installAtQuit && installing > 0:
                report("quit universal-only [\(universalOnly())]")
                exit(0)
            case let .loading(item, _, _):
                let file = item.fileURL?.lastPathComponent
                if file != loadingFile {
                    loadingFile = file
                    report("loading \(file ?? "-")")
                }
            case let .readyToInstall(item):
                report("ready \(item.versionString ?? "-") \(item.fileURL?.lastPathComponent ?? "-") \(item.contentLength) \((driver?.downloadPath as NSString?)?.lastPathComponent ?? "-")")
                if let stageFeed = stageFeed, !staging {
                    staging = true
                    let staged = ExternalUpdateDriver(updater: updater)
                    staged.stagedOver = item
                    stagedDriver = staged
                    stagedStartedAt = CFAbsoluteTimeGetCurrent()
                    report("staging over \(item.versionString ?? "-")")
                    staged.checkForUpdates(at: stageFeed, host: labHost, domain: environment["TG_UPDATE_ARCH_LAB_DOMAIN"])
                    if environment["TG_UPDATE_ARCH_LAB_ALLOW_STAGE_REJECTION"] == "1" {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: waitForStagedResult)
                    }
                    return
                }
                if let tamper = tamper, !tampered, let downloadPath = driver?.downloadPath {
                    tampered = true
                    let updateDirectory = (downloadPath as NSString).deletingLastPathComponent
                    if let name = (try? FileManager.default.contentsOfDirectory(atPath: updateDirectory))?.first {
                        let app = (updateDirectory as NSString).appendingPathComponent(name)
                        if tamper == "modify", let handle = FileHandle(forWritingAtPath: (app as NSString).appendingPathComponent("Contents/Info.plist")) {
                            handle.seekToEndOfFile()
                            handle.write(Data("\n".utf8))
                            handle.closeFile()
                        } else {
                            try? FileManager.default.removeItem(atPath: app)
                            try? FileManager.default.copyItem(atPath: tamper, toPath: app)
                        }
                        report("tampered \(name)")
                    }
                }
                if let current = driver as? ExternalUpdateDriver, current !== labDriver {
                    report("promoted")
                    current.install(withToolAndRelaunch: relaunch, displayingUserInterface: false)
                } else if holdUntilQuit {
                    report("waiting for quit")
                    waitForQuit()
                } else if installAtQuit {
                    updateAppIfNeeded()
                } else {
                    labDriver.install(withToolAndRelaunch: relaunch, displayingUserInterface: false)
                }
            case .installing:
                installing += 1
                let attempt = installing
                report("installing")
                report("universal-only now [\(universalOnly())] plain [\(UpdateArchitecture.plainArchiveVersions.with { $0 }.sorted().joined(separator: ","))] no-delta [\(UpdateArchitecture.fullArchiveVersions.with { $0 }.sorted().joined(separator: ","))]")
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
                    if attempt == installing, stateValue.with({ $0.loadingState }) == .installing {
                        report("exit")
                        exit(0)
                    }
                }
            case let .failed(error):
                var failure: NSError? = error
                while let current = failure {
                    report("failed \(current.domain) \(current.code) \(current.localizedDescription) \(current.localizedFailureReason ?? "")")
                    failure = current.userInfo[NSUnderlyingErrorKey] as? NSError
                }
                exit(2)
            case .uptodate:
                report("uptodate")
                exit(3)
            default:
                break
            }
        })
        DispatchQueue.main.async {
            labDriver.checkForUpdates(at: feed, host: labHost, domain: environment["TG_UPDATE_ARCH_LAB_DOMAIN"])
        }
        app.run()
        observer.dispose()
        return true
    }
}
#endif

#endif
