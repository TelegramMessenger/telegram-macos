import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCore

public protocol LocalBundleRemoteSource: AnyObject {
    func verifiedData(name: String, ext: String) -> Data?
    func availableData(name: String, ext: String) -> Signal<Data, NoError>?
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

    public static func animation(named name: String) -> Signal<Data, NoError>? {
        bytes(name: name, ext: "tgs").map(Signal.single) ?? source.with { $0 }?.availableData(name: name, ext: "tgs")
    }

    public static func installFrames() {
        FrameSource.shared?.resolve("app") { name in
            animation(named: name).map { data in
                FrameSourceResolved(descriptor: .init(contentId: "app/" + name, tintable: true)) { done in
                    data.start(next: { done(.init(data: $0)) }).dispose
                }
            }
        }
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
        let winner = exported.modify { current in
            var current = current
            current[key] = current[key] ?? path
            return current
        }[key]
        if let winner, winner != path {
            Platform.current.regularFiles.removeFile(path)
        }
        return winner
    }

    public static func data(name: String, ext: String) -> Signal<EngineRawMediaResourceData, NoError> {
        fetch(name: name, ext: ext, localPath: { bundlePath(name: name, ext: ext) }, transform: resourceData)
    }

    public static func url(name: String, ext: String) -> Signal<URL, NoError> {
        fetch(name: name, ext: ext, localPath: { path(name: name, ext: ext) }, transform: { URL(fileURLWithPath: $0) })
    }

    private static func fetch<T>(name: String, ext: String, localPath: @escaping () -> String?, transform: @escaping (String) -> T?) -> Signal<T, NoError> {
        Signal { subscriber in
            func send(_ path: String?) -> Bool {
                guard let value = path.flatMap(transform) else { return false }
                subscriber.putNext(value)
                subscriber.putCompletion()
                return true
            }
            if send(localPath()) {
                return EmptyDisposable
            }
            return source.with({ $0 })?.availableData(name: name, ext: ext)?.start(next: { bytes in
                _ = send(export(name: name, ext: ext, data: bytes))
            }) ?? EmptyDisposable
        }
    }

    private static func resourceData(_ path: String) -> EngineRawMediaResourceData? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber, size.int64Value > 0 else {
            return nil
        }
        return EngineRawMediaResourceData(path: path, offset: 0, size: size.int64Value, complete: true)
    }
}
