import Foundation

package struct HTMLWidgetMessage: Hashable {
    package let peerId: Int64
    package let namespace: Int32
    package let id: Int32

    package init(peerId: Int64, namespace: Int32, id: Int32) {
        (self.peerId, self.namespace, self.id) = (peerId, namespace, id)
    }

    package init?(fileName: String) {
        guard fileName.hasSuffix(".json") else { return nil }
        let parts = fileName.dropLast(5).split(separator: "_")
        guard parts.count == 3, let peerId = Int64(parts[0]), let namespace = Int32(parts[1]), let id = Int32(parts[2]) else { return nil }
        self.init(peerId: peerId, namespace: namespace, id: id)
    }

    fileprivate var fileName: String { "\(peerId)_\(namespace)_\(id).json" }
}

package struct HTMLWidgetKey: Hashable {
    let basePath: String
    let message: HTMLWidgetMessage
    private let accountPeerId: Int64
    private let isProfile: Bool

    package init(basePath: String, accountPeerId: Int64, message: HTMLWidgetMessage, isProfile: Bool) {
        (self.basePath, self.accountPeerId, self.message, self.isProfile) = (basePath, accountPeerId, message, isProfile)
    }

    package var path: String {
        HTMLWidgetFiles.directory(basePath: basePath) + "/" + (isProfile ? "\(message.peerId)_profile.json" : message.fileName)
    }
}

package enum HTMLWidgetRemoval {
    case all
    case peer(Int64)
    case messages(Set<HTMLWidgetMessage>)

    func covers(_ message: HTMLWidgetMessage) -> Bool {
        switch self {
        case .all: true
        case let .peer(peerId): message.peerId == peerId
        case let .messages(messages): messages.contains(message)
        }
    }
}

package enum HTMLWidgetFiles {
    package static let maximumSize = 256 * 1024

    static func directory(basePath: String) -> String {
        basePath + "/widget-storage"
    }

    private static func names(basePath: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory(basePath: basePath))) ?? []
    }

    package static func messages(basePath: String) -> [HTMLWidgetMessage] {
        names(basePath: basePath).compactMap(HTMLWidgetMessage.init(fileName:))
    }

    package static func remove(_ removal: HTMLWidgetRemoval, basePath: String) {
        let directory = directory(basePath: basePath)
        let paths: [String] = switch removal {
        case .all: [directory]
        case let .peer(peerId): names(basePath: basePath).filter { $0.hasPrefix("\(peerId)_") }.map { directory + "/" + $0 }
        case let .messages(messages): messages.map { directory + "/" + $0.fileName }
        }
        for path in paths {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    package static func data(atPath path: String) -> Data? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path), let size = attributes[.size] as? NSNumber, size.intValue <= maximumSize else {
            return nil
        }
        return try? Data(contentsOf: URL(fileURLWithPath: path))
    }

    package static func write(_ values: [String: String], key: HTMLWidgetKey) {
        let url = URL(fileURLWithPath: key.path)
        if values.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard FileManager.default.fileExists(atPath: key.basePath), let data = try? JSONSerialization.data(withJSONObject: values) else {
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
