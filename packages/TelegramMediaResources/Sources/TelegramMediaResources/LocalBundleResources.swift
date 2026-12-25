import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit

public protocol LocalBundleRemoteSource: AnyObject {
    func verifiedData(name: String, ext: String) -> Data?
    func availableData(name: String, ext: String) -> Signal<Data, NoError>
}

public enum LocalBundleResources {
    private static let source = Atomic<LocalBundleRemoteSource?>(value: nil)
    private static let exported = Atomic<[String: String]>(value: [:])
    private static let directory: String = {
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("remote-animations-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)")
        _ = Platform.current.regularFiles.createPrivateDirectory(path)
        return path
    }()

    public static func install(_ value: LocalBundleRemoteSource) {
        _ = source.swap(value)
    }

    public static func bundlePath(name: String, ext: String) -> String? {
        return Bundle.main.path(forResource: name, ofType: ext)
    }

    public static func bytes(name: String, ext: String) -> Data? {
        if let path = bundlePath(name: name, ext: ext) {
            return try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped)
        }
        return source.with { $0 }?.verifiedData(name: name, ext: ext)
    }

    public static func path(name: String, ext: String) -> String? {
        if let path = bundlePath(name: name, ext: ext) {
            return path
        }
        guard let data = source.with({ $0 })?.verifiedData(name: name, ext: ext) else {
            return nil
        }
        return export(name: name, ext: ext, data: data)
    }

    static func export(name: String, ext: String, data: Data) -> String? {
        let key = "\(name).\(ext)"
        if let path = exported.with({ $0[key] }) {
            return path
        }
        guard Platform.current.regularFiles.isOwnedDirectory(directory) else {
            return nil
        }
        let path = (directory as NSString).appendingPathComponent("\(UUID().uuidString).\(ext)")
        guard FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            return nil
        }
        return exported.modify { current in
            var current = current
            if current[key] == nil {
                current[key] = path
            }
            return current
        }[key]
    }

    public static func data(name: String, ext: String) -> Signal<MediaResourceData, NoError> {
        return Signal { subscriber in
            if let path = bundlePath(name: name, ext: ext), let data = resourceData(path) {
                subscriber.putNext(data)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            guard let remote = source.with({ $0 }) else {
                return EmptyDisposable
            }
            return remote.availableData(name: name, ext: ext).start(next: { bytes in
                if let path = export(name: name, ext: ext, data: bytes), let data = resourceData(path) {
                    subscriber.putNext(data)
                    subscriber.putCompletion()
                }
            })
        }
    }

    public static func url(name: String, ext: String) -> Signal<URL, NoError> {
        return Signal { subscriber in
            if let path = path(name: name, ext: ext) {
                subscriber.putNext(URL(fileURLWithPath: path))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            guard let remote = source.with({ $0 }) else {
                return EmptyDisposable
            }
            return remote.availableData(name: name, ext: ext).start(next: { bytes in
                if let path = export(name: name, ext: ext, data: bytes) {
                    subscriber.putNext(URL(fileURLWithPath: path))
                    subscriber.putCompletion()
                }
            })
        }
    }

    private static func resourceData(_ path: String) -> MediaResourceData? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber, size.int64Value > 0 else {
            return nil
        }
        return MediaResourceData(path: path, offset: 0, size: size.int64Value, complete: true)
    }
}
