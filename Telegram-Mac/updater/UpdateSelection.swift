#if !APP_STORE
import Foundation
import FoundationUtils
import Sparkle

@objc private protocol UpdateAppcastFactory {
    func configureUpdater(_ updater: SPUUpdater, identifier: String)
    func setRelaunch(_ relaunch: Bool, forUpdater updater: SPUUpdater)
    func appcast(withData data: Data, hostVersion: String) -> SUAppcast?
    func item(withProperties properties: NSDictionary, hostVersion: String) -> SUAppcastItem?
}

enum UpdateAppcast {
    private static var factory: AnyObject? {
        return NSClassFromString("TelegramAppcastFactory")
    }

    static var isAvailable: Bool {
        return factory != nil
    }

    static func configure(_ updater: SPUUpdater, identifier: String) {
        factory?.configureUpdater?(updater, identifier: identifier)
    }

    static func setRelaunch(_ relaunch: Bool, for updater: SPUUpdater) {
        factory?.setRelaunch?(relaunch, forUpdater: updater)
    }

    static func parse(_ verifiedData: Data, hostVersion: String) -> SUAppcast? {
        return factory?.appcast?(withData: verifiedData, hostVersion: hostVersion)
    }

    static func item(_ properties: [AnyHashable: Any], hostVersion: String = "0") -> SUAppcastItem? {
        return factory?.item?(withProperties: properties as NSDictionary, hostVersion: hostVersion)
    }

    static func eligible(_ item: SUAppcastItem) -> Bool {
        return !item.isForbidden && !item.isDeltaUpdate && !item.isInformationOnlyUpdate && item.isMacOsUpdate && item.minimumOperatingSystemVersionIsOK && item.maximumOperatingSystemVersionIsOK && item.minimumUpdateVersionIsOK && item.arm64HardwareRequirementIsOK
    }

    static func isNewer(_ version: String, than current: String) -> Bool {
        return SUStandardVersionComparator().compareVersion(current, toVersion: version) == .orderedAscending
    }

    static func hasNewerUpdate(in appcast: SUAppcast, than version: String) -> Bool {
        return appcast.items.contains { eligible($0) && isNewer($0.versionString, than: version) }
    }

    static func failure(_ code: SUError, _ reason: String) -> NSError {
        return NSError(domain: SUSparkleErrorDomain, code: Int(code.rawValue), userInfo: [NSLocalizedDescriptionKey: reason])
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

    var internalUrl: String? {
        return enclosureAttributes["internalUrl"] as? String
    }

    var environment: String? {
        return enclosureAttributes["environment"] as? String
    }

    var fileName: String? {
        return enclosureAttributes["fileName"] as? String
    }

    func withoutNativeDeltas() -> SUAppcastItem {
        var properties = propertiesDictionary
        properties.removeValue(forKey: "sparkle:deltas")
        return UpdateAppcast.item(properties) ?? SUAppcastItem.empty()
    }

    var updateText: String {
        return UpdateFeed.plainText(itemDescription ?? "")
    }

    var versionTitle: String {
        return "Version \(displayVersionString) (\(versionString))"
    }
}

extension SignedUpdateFeed {
    static func content(_ data: Data, publicKey: String) -> Data? {
        return UpdateFeed.signedContent(data).flatMap { verify($0.content, signature: $0.signature, publicKey: publicKey) ? $0.content : nil }
    }
}

enum UpdateArchitecture {

    struct HostFacts {
        let extractsArm64Xz: Bool
        let codeDirectoryHash: String?

        static let unknown = HostFacts(extractsArm64Xz: false, codeDirectoryHash: nil)
    }

    enum Fallback: String, CaseIterable {
        case fullArchive = "telegram.updater.noDeltaVersions"
        case plainArchive = "telegram.updater.plainArm64Versions"
        case universal = "telegram.updater.universalOnlyVersions"
    }

    static let arm64XzVariant = "arm64Bcj"
    static let baseCodeDirectoryHashKey = "telegramBaseCDHash"
    private static let maximumDeltas = 8
    private static let arm64XzProbe = Data(base64Encoded: "/Td6WFoAAATm1rRGAgEKACEBAACqUqc54Cf/AH1uADgcieYjQUOwkQvlY8OGgFuZx5Qcj02EngOJPNaI3ZTJGLxuRLeYNDmBbIWozyZrPZ2uPyiZ03s7LmMYCj4+z/8GrUy+p3iXoDhor44jTfESaw6K1Fc215ceoJjvAC8mxxE2NzRBs+XTZf6BQp4dQuCJGQDTcQ36QGjJM6wAAAAAAI2NrQi/moq1AAGZAYBQAABtIrlFscRn+wIAAAAABFla") ?? Data()
    private static let arm64XzProbeContents = Data("telegram arm64 xz probe\n".utf8)
    private static let arm64XzSupported = probeArm64Xz()
    private static let enclosureKeys: [(key: String, suffix: String)] = [
        ("url", "Url"),
        ("length", "Length"),
        ("sparkle:dsaSignature", "DsaSignature"),
        ("sparkle:edSignature", "EdSignature"),
        ("fileName", "FileName"),
        ("internalUrl", "InternalUrl")
    ]

    static func versions(_ fallback: Fallback) -> Set<String> {
        return Set(UserDefaults.standard.stringArray(forKey: fallback.rawValue) ?? [])
    }

    private static func store(_ versions: Set<String>, _ fallback: Fallback) {
        if versions.isEmpty {
            UserDefaults.standard.removeObject(forKey: fallback.rawValue)
        } else {
            UserDefaults.standard.set(versions.sorted(), forKey: fallback.rawValue)
        }
    }

    static func archiveName(_ item: SUAppcastItem?) -> String? {
        guard let item else {
            return nil
        }
        if item.isDeltaUpdate || item.fileURL?.path.hasSuffix(".delta") == true {
            return "Telegram.app.delta"
        }
        return item.fileURL?.path.hasSuffix(".tar.xz") == true ? "Telegram.app.tar.xz" : nil
    }

    private static func probeArm64Xz() -> Bool {
        let process = Process()
        let exited = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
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

    static func hostFacts(bundleURL: URL) -> HostFacts {
        return HostFacts(extractsArm64Xz: arm64XzSupported, codeDirectoryHash: UpdateHost.codeDirectoryHash(bundleURL))
    }

    static var extractsXzArchives: Bool {
        let minimum = OperatingSystemVersion(majorVersion: 10, minorVersion: 15, patchVersion: 0)
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(minimum)
    }

    static func retriesWithUniversal(_ error: Error?) -> Bool {
        let codes: [SUError] = [.downloadError, .unarchivingError, .signatureError, .validationError]
        var current = error as NSError?
        for _ in 0 ..< 8 {
            guard let error = current else {
                return false
            }
            if error.domain == SUSparkleErrorDomain && codes.contains(where: { Int($0.rawValue) == error.code }) {
                return true
            }
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    static var isTranslated: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &value, &size, nil, 0) == 0 && value == 1
    }

    static var current: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    private static func swapped(_ enclosure: [String: String], prefix: String) -> [String: String]? {
        var swapped = enclosure
        for (key, suffix) in enclosureKeys where enclosure[key] != nil {
            guard let value = enclosure[prefix + suffix], !value.isEmpty else {
                return nil
            }
            swapped[key] = value
        }
        return swapped
    }

    private static func delta(_ enclosure: [String: String], version: String, installedVersion: String?, codeDirectoryHash: String?) -> [String: String]? {
        guard let installedVersion, let codeDirectoryHash else {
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
            delta["sparkle:shortVersionString"] = enclosure["sparkle:shortVersionString"]
            return delta
        }
        return nil
    }

    static func item(_ item: SUAppcastItem, architecture: String, facts: HostFacts, installedVersion: String?, allowsArm64Xz: Bool, allowsDelta: Bool) -> (item: SUAppcastItem, variant: String)? {
        let properties = item.propertiesDictionary
        guard let enclosure = properties["enclosure"] as? [String: String] else {
            return nil
        }
        let variants = architecture == "arm64" && facts.extractsArm64Xz && allowsArm64Xz ? [arm64XzVariant, architecture] : [architecture]
        for variant in variants {
            guard let archEnclosure = swapped(enclosure, prefix: variant) else {
                continue
            }
            var archProperties = properties
            archProperties["enclosure"] = archEnclosure
            archProperties.removeValue(forKey: "sparkle:deltas")
            if architecture == "arm64", allowsDelta, let delta = delta(enclosure, version: item.versionString, installedVersion: installedVersion, codeDirectoryHash: facts.codeDirectoryHash) {
                archProperties["sparkle:deltas"] = [delta]
            }
            guard let archItem = UpdateAppcast.item(archProperties, hostVersion: installedVersion ?? "0") else {
                continue
            }
            return archiveName(archItem) != nil && !extractsXzArchives ? nil : (archItem, variant)
        }
        return nil
    }

    private static func strippingNativeDeltas(_ item: SUAppcastItem) -> SUAppcastItem? {
        var properties = item.propertiesDictionary
        guard properties["sparkle:deltas"] != nil || !(item.deltaUpdates?.isEmpty ?? true) else {
            return item
        }
        properties.removeValue(forKey: "sparkle:deltas")
        return UpdateAppcast.item(properties)
    }

    static func items(_ input: [SUAppcastItem], installedVersion: String?, facts: HostFacts) -> (items: [SUAppcastItem], archVariants: [String: String]) {
        if let installedVersion {
            forgetFallbacks { SUStandardVersionComparator().compareVersion($0, toVersion: installedVersion) != .orderedDescending }
        }
        let keepsUniversal = isTranslated
        let architecture = current
        let universal = versions(.universal)
        let plain = versions(.plainArchive)
        let full = versions(.fullArchive)
        var archVariants: [String: String] = [:]
        let items = input.compactMap { item -> SUAppcastItem? in
            let version = item.versionString
            if !keepsUniversal, !universal.contains(version), let chosen = self.item(item, architecture: architecture, facts: facts, installedVersion: installedVersion, allowsArm64Xz: !plain.contains(version), allowsDelta: !full.contains(version)) {
                archVariants[version] = chosen.variant
                return chosen.item
            }
            return strippingNativeDeltas(item)
        }
        return (items, archVariants)
    }

    static func fallBack(version: String, to fallback: Fallback) -> Bool {
        var marked = versions(fallback)
        guard marked.insert(version).inserted else {
            return false
        }
        store(marked, fallback)
        return true
    }

    static func forgetFallbacks(olderThan selected: String) {
        forgetFallbacks { SUStandardVersionComparator().compareVersion($0, toVersion: selected) == .orderedAscending }
    }

    private static func forgetFallbacks(where obsolete: (String) -> Bool) {
        for fallback in Fallback.allCases {
            let marked = versions(fallback)
            let kept = marked.filter { !obsolete($0) }
            if kept.count != marked.count {
                store(kept, fallback)
            }
        }
    }
}
#endif
