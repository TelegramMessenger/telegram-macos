import Foundation
import PlatformServices

public let localWipeMarkerName = ".local-wipe-pending"
public let localWipeLeftoverPrefix = ".wipe-leftover-"

public enum LocalWipeResult: Equatable {
    case notPending
    case invalidMarker(removed: Bool)
    case wiped(deviceKeyDeleted: Bool)
    case failed
}

public func databaseDeviceKeyAccount(rootPath: String) -> String {
    "profile." + ((rootPath as NSString).standardizingPath as NSString).lastPathComponent
}

public func localWipeMarkerContents(rootPath: String) -> Data {
    Data(("telegram.local-wipe.v1\n" + databaseDeviceKeyAccount(rootPath: rootPath) + "\n").utf8)
}

private func marker(_ rootPath: String) -> URL { item(localWipeMarkerName, in: rootPath) }

private func item(_ name: String, in folder: String) -> URL { URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(name, isDirectory: false) }

public func localWipeMarkerExists(rootPath: String) -> Bool { PlatformFiles.kind(marker(rootPath)) != .missing }

public func isLocalWipePending(rootPath: String) -> Bool {
    let expected = [UInt8](localWipeMarkerContents(rootPath: rootPath))
    return PlatformFiles.contents(marker(rootPath), maximumLength: expected.count) == expected
}

public func writeLocalWipeMarker(rootPath: String) -> Bool {
    PlatformFiles.removeUnfinished(marker(rootPath))
    return PlatformFiles.save([UInt8](localWipeMarkerContents(rootPath: rootPath)), to: marker(rootPath))
        && PlatformFiles.synchronize(URL(fileURLWithPath: rootPath, isDirectory: true)) && isLocalWipePending(rootPath: rootPath)
}

private func makeWritable(_ folder: URL) {
    guard PlatformFiles.kind(folder) == .directory else { return }
    PlatformFiles.makeWritable(folder)
    PlatformFiles.entries(folder)?.forEach { makeWritable(item($0, in: folder.path)) }
}

private func removeItem(_ url: URL) -> Bool {
    func isRemoved() -> Bool { (try? FileManager.default.removeItem(at: url)) != nil || PlatformFiles.kind(url) == .missing }
    if isRemoved() { return true }
    makeWritable(url)
    return isRemoved()
}

private func moveAside(in rootPath: String, removeFirst: Bool, where matches: (String) -> Bool) -> Bool {
    let root = URL(fileURLWithPath: rootPath, isDirectory: true)
    for attempt in 0 ... 3 {
        guard let entries = PlatformFiles.entries(root) else { return false }
        let remaining = entries.filter { !$0.hasPrefix(localWipeLeftoverPrefix) && matches($0) }
        if remaining.isEmpty {
            _ = PlatformFiles.synchronize(root)
            return true
        }
        guard attempt < 3 else { break }
        for url in remaining.map({ item($0, in: rootPath) }) where !(removeFirst && removeItem(url)) {
            if !PlatformFiles.move(url, over: item(localWipeLeftoverPrefix + UUID().uuidString, in: rootPath)) { _ = removeItem(url) }
        }
    }
    return false
}

private func empty(_ url: URL) {
    switch PlatformFiles.kind(url) {
    case .directory: PlatformFiles.entries(url)?.forEach { empty(item($0, in: url.path)) }
    case .file: PlatformFiles.empty(url)
    default: break
    }
}

public func removeLocalWipeLeftovers(rootPath: String) -> Int {
    let leftovers = (PlatformFiles.entries(URL(fileURLWithPath: rootPath, isDirectory: true)) ?? []).filter { $0.hasPrefix(localWipeLeftoverPrefix) }.map { item($0, in: rootPath) }
    let remaining = leftovers.filter { !removeItem($0) }
    remaining.forEach(empty)
    return remaining.count
}

public func shredLocalDatabaseKey(rootPath: String, deleteDeviceKey: (String) -> Bool) -> Bool {
    let isRemoved = moveAside(in: rootPath, removeFirst: true, where: { $0.hasPrefix(".tempkey") })
    return deleteDeviceKey(rootPath) && isRemoved
}

public func performPendingLocalWipe(rootPath: String, keeping: Set<String> = [], keepsMarker: Bool = false, deleteDeviceKey: (String) -> Bool) -> LocalWipeResult {
    let file = marker(rootPath)
    guard isLocalWipePending(rootPath: rootPath) else {
        return PlatformFiles.kind(file) == .missing ? .notPending : .invalidMarker(removed: removeItem(file))
    }
    _ = moveAside(in: rootPath, removeFirst: true, where: { $0.hasPrefix(".tempkey") })
    let deviceKeyDeleted = deleteDeviceKey(rootPath)
    guard moveAside(in: rootPath, removeFirst: false, where: { $0 != localWipeMarkerName && !keeping.contains($0) }),
          keepsMarker || PlatformFiles.remove(file) || PlatformFiles.kind(file) == .missing else { return .failed }
    _ = PlatformFiles.synchronize(URL(fileURLWithPath: rootPath, isDirectory: true))
    return .wiped(deviceKeyDeleted: deviceKeyDeleted)
}
