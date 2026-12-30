import Foundation
import LoomCore

public enum LoomWidgetProfile {
    public static let maximumSourceBytes = 64 << 10
    public static let maximumPackageBytes = 256 << 10
    public static let maximumPackageDocuments = 24
    public static let maximumDocumentBytes = 512 << 10
    public static let maximumElements = 2048
    public static let libraries = LoomLibraries.standard.granted(Set([
        LoomStandardLibrary.format, LoomStandardLibrary.text, LoomStandardLibrary.time,
        LoomStandardLibrary.motion, LoomStandardLibrary.p2d, LoomStandardLibrary.g3d
    ].flatMap { $0.functions.map(\.name) }))

    public static func violation(_ document: Document) -> String? {
        LoomPageRules.violation(document.encoded(), set: "widget")?.reason
    }
}
