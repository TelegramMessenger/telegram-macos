import LoomCore
import AVFoundation
import Cocoa
import CoreMediaIO
import SwiftSignalKit
import LoomAppKit

public let appName = "Telegram"
public let kMediaImageExt = "jpg"
public let kMediaGifExt = "mov"
public let kMediaVideoExt = "mp4"

public var systemAppearance: NSAppearance {
    Platform.current.application.nativeAppearance
}

public typealias EntryChanges<Item> = (deleted: [Int], inserted: [(Int, Item)], updated: [(Int, Item)])

public func entryChanges<T, R: Comparable, ID: Hashable>(_ left: [R]?, right: [R], id: (R) -> ID, reversed: Bool = false, _ convert: (R) -> T) -> EntryChanges<T> {
    guard let left else {
        return ([], (reversed ? Array(right.reversed()) : right).enumerated().map { ($0.offset, convert($0.element)) }, [])
    }
    let sorted = LoomListMerge.mergeSorted(left: left, right: right, id: id, isEqual: ==, comesBefore: <)
    guard sorted != nil || Set(right.map(id)).count == right.count else {
        let rows = reversed ? Array(right.reversed()) : right
        return (Array(left.indices), rows.enumerated().map { ($0.offset, convert($0.element)) }, [])
    }
    let changes = sorted ?? LoomListMerge.mergeKeyed(left: left, right: right, id: id, isEqual: ==)
    var created: [ID: T] = [:]
    func row(_ index: Int, _ entry: R) -> (Int, T) {
        let key = id(entry)
        let item = created[key] ?? convert(entry)
        created[key] = item
        return (reversed ? right.count - index - 1 : index, item)
    }
    let inserted = changes.inserted.map { row($0.newIndex, $0.item) }
    let updated = changes.updated.map { row($0.newIndex, $0.item) }
    guard reversed else { return (changes.removed, inserted, updated) }
    return (changes.removed.reversed().map { left.count - $0 - 1 }, Array(inserted.reversed()), Array(updated.reversed()))
}

public func DALDevices() -> [AVCaptureDevice] {
    (AVCaptureDevice.devices(for: .video) + AVCaptureDevice.devices(for: .muxed)).filter { $0.isConnected && !$0.isSuspended }
}

public func shouldBeMirrored(_ device: AVCaptureDevice) -> Bool {
    guard device.hasMediaType(.video) else { return false }
    guard let id = device.value(forKey: "_connectionID") as? CMIOObjectID else { return true }
    var address = CMIOObjectPropertyAddress(
        mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyLatency),
        mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
        mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
    )
    var dataSize: UInt32 = 0
    return CMIOObjectGetPropertyDataSize(id, &address, 0, nil, &dataSize) != OSStatus(kCMIOHardwareNoError)
}
