private let updates_channel_xml = "update_lab_feed"

private final class AccountContext {
    let account = 0
}

private enum InternalUpdaterError: Error {
    case xmlLoad
    case archiveLoad
}

private enum AppUpdateDownloadResult {
    case started(Int)
    case progress(Int, Int)
    case finished(String)
}

private final class ChannelSignal<T> {
    private let receive: (@escaping (T) -> Void, @escaping (InternalUpdaterError) -> Void) -> Void

    init(_ receive: @escaping (@escaping (T) -> Void, @escaping (InternalUpdaterError) -> Void) -> Void) {
        self.receive = receive
    }

    static func fail(_ error: InternalUpdaterError) -> ChannelSignal<T> {
        return ChannelSignal { _, failure in failure(error) }
    }

    func start(next: @escaping (T) -> Void, error: @escaping (InternalUpdaterError) -> Void) -> Disposable {
        let cancelled = Atomic(value: false)
        DispatchQueue.main.async {
            if !cancelled.with({ $0 }) {
                self.receive(next, error)
            }
        }
        return ActionDisposable { _ = cancelled.swap(true) }
    }
}

infix operator |> : AdditionPrecedence

private func |> <T, U>(value: T, transform: (T) -> U) -> U {
    return transform(value)
}

private func deliverOnMainQueue<T>(_ signal: ChannelSignal<T>) -> ChannelSignal<T> {
    return signal
}

private func timeout<T>(_ interval: Double, queue: Queue, alternate: ChannelSignal<T>) -> (ChannelSignal<T>) -> ChannelSignal<T> {
    return { $0 }
}

private func requestUpdatesXml(account: Int, source: String) -> ChannelSignal<Data> {
    return ChannelSignal { next, failure in
        guard source == updates_channel_xml,
              let path = ProcessInfo.processInfo.environment["TG_UPDATE_ARCH_LAB_CHANNEL_FEED"],
              let bytes = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            failure(.xmlLoad)
            return
        }
        UpdateArchive.labReport?("channel feed received")
        next(bytes)
    }
}

private func downloadAppUpdate(account: Int, source: String, messageId: Int32) -> ChannelSignal<AppUpdateDownloadResult> {
    return ChannelSignal { next, failure in
        guard source == "update_lab_files", messageId == 1,
              let path = ProcessInfo.processInfo.environment["TG_UPDATE_ARCH_LAB_CHANNEL_ARCHIVE"],
              let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int else {
            failure(.archiveLoad)
            return
        }
        UpdateArchive.labReport?("channel archive received")
        next(.started(size))
        next(.progress(size, size))
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TG_UPDATE_ARCH_LAB_CHANNEL_EXPORT_ROOT"] ?? NSTemporaryDirectory())
        let directory = root.appendingPathComponent("tg-update-" + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let archive = directory.appendingPathComponent("archive")
            try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: archive)
            next(.finished(archive.path))
        } catch {
            try? FileManager.default.removeItem(at: directory)
            failure(.archiveLoad)
        }
    }
}

private enum ChannelLink {
    case followResolvedName(Int, String, Int32?, Int, AccountContext, Int, Int)
    case invalid
}

private func inApp(for link: NSString, context: AccountContext, peerId: Int?, openInfo: (Int, Int, Int, Int) -> Void, hashtag: Any?, command: Any?, applyProxy: Any?, confirm: Bool) -> ChannelLink {
    guard let url = URL(string: link as String), url.host == "t.me", url.pathComponents.count == 3 else {
        return .invalid
    }
    return .followResolvedName(0, url.pathComponents[1], Int32(url.pathComponents[2]), 0, context, 0, 0)
}

if ProcessInfo.processInfo.environment["TG_UPDATE_ARCH_LAB_CHANNEL_FEED"] != nil {
    UpdateArchitectureLab.channelDriverFactory = { InternalUpdateDriver(updater: $0, context: AccountContext()) }
}
