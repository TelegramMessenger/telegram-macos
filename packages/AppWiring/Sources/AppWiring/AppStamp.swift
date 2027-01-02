import Foundation
import LoomCore
import LoomUpdates

public struct AppStamp {
    public let flavour: String?, abi: String?, build: String?, publicKey: String?
    private let programs: [String]

    public init(_ info: [String: Any] = Bundle.main.infoDictionary ?? [:], programs: [String] = [Bundle.main.executablePath].compactMap { $0 }) {
        (flavour, abi) = (info["TGLoomFlavour"] as? String, info["TGLoomABI"] as? String)
        (build, publicKey) = (info["CFBundleVersion"] as? String, info["SUPublicEDKey"] as? String)
        self.programs = programs
    }

    public var launch: String {
        if let abi, !abi.isEmpty { return abi }
        let stamps = programs.sorted().compactMap { path -> String? in
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
            let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            return "\((path as NSString).lastPathComponent):\(Int64(modified)):\(size)"
        }
        return "unstamped-\(Document.formatVersion)-" + LoomUpdateFormat.sha256(Data(stamps.joined(separator: ",").utf8))
    }

    public func customizations(in folder: URL) -> URL {
        let name = flavour.flatMap { !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } ? $0 : nil } ?? "app"
        return folder.appendingPathComponent("Telegram Loom Customizations", isDirectory: true).appendingPathComponent(name, isDirectory: true)
    }
}
