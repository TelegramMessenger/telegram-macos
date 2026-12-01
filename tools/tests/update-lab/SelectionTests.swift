import Cocoa
import Sparkle

var checks = 0
func check(_ value: @autoclosure () -> Bool, _ name: String) {
    if !value() {
        fatalError(name)
    }
    checks += 1
}

let ed = Data(repeating: 1, count: 64).base64EncodedString()
let dsa = Data(repeating: 2, count: 48).base64EncodedString()
var enclosure = ["url": "https://example.org/universal.zip", "length": "100", "sparkle:version": "101", "sparkle:dsaSignature": dsa, "sparkle:edSignature": ed, "internalUrl": "https://t.me/lab_files/1", "fileName": "universal.zip"]
for variant in ["arm64", "arm64Bcj", "x86_64"] {
    enclosure[variant + "Url"] = "https://example.org/\(variant).tar.xz"
    enclosure[variant + "Length"] = "50"
    enclosure[variant + "DsaSignature"] = dsa
    enclosure[variant + "EdSignature"] = ed
    enclosure[variant + "InternalUrl"] = "https://t.me/lab_files/2"
    enclosure[variant + "FileName"] = "\(variant).tar.xz"
}

func selection(_ enclosure: [String: String], architecture: String = "arm64", translated: Bool = false, os: Int = 15, bcj: Bool = false, cdhash: String? = nil) -> SUAppcastItem {
    UpdateArchitecture.labOverride = architecture
    UpdateArchitecture.labTranslated = translated
    UpdateArchitecture.labSystemVersion = OperatingSystemVersion(majorVersion: 10, minorVersion: os, patchVersion: 0)
    let item = SUAppcastItem(dictionary: ["enclosure": enclosure, "sparkle:deltas": [["url": "https://example.org/native.delta", "sparkle:deltaFrom": "100", "sparkle:version": "101", "length": "1", "sparkle:dsaSignature": dsa]]])!
    let facts = UpdateArchitecture.HostFacts(extractsArm64Xz: bcj, codeDirectoryHash: cdhash)
    let selected = UpdateArchitecture.items([item], domain: nil, installedVersion: "100", facts: facts)
    return selected.items.first!
}

UpdateArchitecture.labResetUniversalOnly()
check(selection(enclosure).fileURL!.lastPathComponent == "arm64.tar.xz", "arm64 selection")
check(selection(enclosure, architecture: "x86_64").fileURL!.lastPathComponent == "x86_64.tar.xz", "Intel selection")
check(selection(enclosure, architecture: "x86_64", translated: true).fileURL!.lastPathComponent == "universal.zip", "Rosetta remains universal")
check(selection(enclosure, architecture: "x86_64", os: 14).fileURL!.lastPathComponent == "universal.zip", "10.14 remains universal")
check(selection(enclosure, architecture: "x86_64", os: 13).fileURL!.lastPathComponent == "universal.zip", "10.13 remains universal")
check(selection(enclosure, bcj: true).fileURL!.lastPathComponent == "arm64Bcj.tar.xz", "ARM64 filter selection")
check(selection(enclosure).deltaUpdates?.isEmpty ?? true, "native deltas are stripped")
var incomplete = enclosure
incomplete.removeValue(forKey: "arm64EdSignature")
check(selection(incomplete).fileURL!.lastPathComponent == "universal.zip", "missing variant EdDSA falls back")
incomplete = enclosure
incomplete.removeValue(forKey: "arm64DsaSignature")
check(selection(incomplete).fileURL!.lastPathComponent == "universal.zip", "missing variant DSA falls back")
incomplete = enclosure
incomplete.removeValue(forKey: "arm64InternalUrl")
check(selection(incomplete).fileURL!.lastPathComponent == "universal.zip", "partial transport metadata falls back")
check(UpdateArchitecture.fallBack(version: "101", to: .plainArchive), "records plain fallback")
check(selection(enclosure, bcj: true).fileURL!.lastPathComponent == "arm64.tar.xz", "plain fallback skips ARM64 filter")
check(UpdateArchitecture.fallBack(version: "101", to: .universal), "records universal fallback")
check(selection(enclosure).fileURL!.lastPathComponent == "universal.zip", "universal fallback selection")
check(!UpdateArchitecture.fallBack(version: "101", to: .universal), "fallback cannot loop")
UpdateArchitecture.forgetFallbacks(olderThan: "102")
check(selection(enclosure).fileURL!.lastPathComponent == "arm64.tar.xz", "newer version clears fallback")
UpdateArchitecture.labResetUniversalOnly()
var deltaEnclosure = enclosure
for (key, value) in ["From": "100", "CDHash": "abcd", "Url": "https://example.org/helper.delta", "Length": "10", "DsaSignature": dsa, "EdSignature": ed, "FileName": "helper.delta", "InternalUrl": "https://t.me/lab_files/3"] {
    deltaEnclosure["arm64Delta0" + key] = value
}
let deltaItem = selection(deltaEnclosure, cdhash: "abcd").deltaUpdates?["100"] as? SUAppcastItem
let deltaAttributes = deltaItem?.propertiesDictionary["enclosure"] as? [String: String]
check(deltaAttributes?["sparkle:edSignature"] == ed, "helper delta retains its EdDSA signature")
deltaEnclosure.removeValue(forKey: "arm64Delta0EdSignature")
check(selection(deltaEnclosure, cdhash: "abcd").deltaUpdates?.isEmpty ?? true, "missing delta EdDSA uses full archive")
let stagedXML = Data("""
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><enclosure url="https://example.org/new.zip" sparkle:version="102" length="100" sparkle:edSignature="\(ed)"/></item></channel></rss>
""".utf8)
let parsed = UpdateAppcast.parse(stagedXML, hostVersion: "100")!
check(UpdateAppcast.hasNewerUpdate(in: parsed, than: "101"), "staging recognizes a newer eligible update before cancelling ready")
check(!UpdateAppcast.hasNewerUpdate(in: parsed, than: "102"), "staging leaves the same ready version intact")
check(UpdateAppcast.parse(Data("<rss>".utf8), hostVersion: "100") == nil, "malformed staged feed leaves ready untouched")

check(UpdateArchitecture.retriesWithUniversal(NSError(domain: SUSparkleErrorDomain, code: Int(SUError.validationError.rawValue))), "Sparkle 2 validation failure permits archive fallback")
check(UpdateArchitecture.retriesWithUniversal(NSError(domain: SUSparkleErrorDomain, code: Int(SUError.installationError.rawValue), userInfo: [NSUnderlyingErrorKey: NSError(domain: SUSparkleErrorDomain, code: Int(SUError.signatureError.rawValue))])), "nested Sparkle 2 signature failure permits archive fallback")
check(!UpdateArchitecture.retriesWithUniversal(NSError(domain: SUSparkleErrorDomain, code: Int(SUError.installationWriteNoPermissionError.rawValue))), "installation permissions do not trigger archive fallback")

print("PASS \(checks) selection checks")
