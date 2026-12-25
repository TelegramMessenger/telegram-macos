import Foundation
import HLSPlayback
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import XCTest
@testable import LottiePlayer
#if canImport(OpenSSLEncryption)
import OpenSSLEncryption
private typealias Encryption = OpenSSLEncryptionProvider
#else
import EncryptionProvider
private typealias Encryption = PortableEncryptionProvider
#endif

private final class SilentServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}
    func add(_ request: NetworkEngineRequest) -> Disposable { EmptyDisposable }
}

final class TimingProbe {
    private let lock = NSLock()
    private var waiting: [(IsolatedMediaTiming?) -> Void] = []
    private var files: [String] = []
    private var contents: [Data] = []
    var isPaused = false
    var paths: [String] { lock.withLock { files } }
    var parts: [Data] { lock.withLock { contents } }

    func read(path: String, completion: @escaping (IsolatedMediaTiming?) -> Void) {
        let data = FileManager.default.contents(atPath: path) ?? Data()
        let isPaused = lock.withLock {
            files.append(path)
            contents.append(data)
            if self.isPaused { waiting.append { _ in completion(Self.timing(data)) } }
            return self.isPaused
        }
        if !isPaused { completion(Self.timing(data)) }
    }

    func resume() {
        let waiting = lock.withLock { () -> [(IsolatedMediaTiming?) -> Void] in
            defer { self.waiting = [] }
            isPaused = false
            return self.waiting
        }
        waiting.forEach { $0(nil) }
    }

    private static func timing(_ part: Data) -> IsolatedMediaTiming? {
        guard let segment = part.last, segment < 0xff else { return nil }
        let start = Double(segment) * 5
        return IsolatedMediaTiming(audio: (start, 4.5), video: (start, 5), videoCodecName: "h264")
    }
}

class GalleryPlayerTestCase: XCTestCase {
    private static let environment: Void = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        TempBox.initializeShared(basePath: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path, processType: "tests", launchSpecificId: 1)
    }()

    let probe = TimingProbe()
    private(set) var engine: TelegramEngine!
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try super.setUpWithError()
        _ = Self.environment
        engine = TelegramEngine(account: try openAccount())
    }

    override func tearDown() {
        engine = nil
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    func file(_ id: Int64, codec: String? = "h264", height: Int32 = 480, size: Int64? = 2100, alternatives: [TelegramMediaFile] = []) -> TelegramMediaFile {
        let video = TelegramMediaFileAttribute.Video(duration: 10, size: PixelDimensions(width: height * 16 / 9, height: height), flags: [], preloadSize: nil, coverTime: nil, videoCodec: codec)
        return makeFile(id, mimeType: "video/mp4", size: size, attributes: [video], alternatives: alternatives)
    }

    func adaptiveFile(heights: [Int32] = [480, 720], broken: Set<Int32> = [], bytes: Data = GalleryPlayerTestCase.bytes) -> TelegramMediaFile {
        file(1, alternatives: heights.flatMap { height -> [TelegramMediaFile] in
            let video = file(Int64(height), height: height)
            let playlist = makeFile(Int64(height) + 1, mimeType: "application/x-mpegurl", attributes: [.FileName(fileName: "mtproto:\(height)")])
            let segments = [100, 1100].map { "#EXTINF:5\n#EXT-X-BYTERANGE:1000@\($0)\nmtproto:\(height)\n" }.joined()
            let text = broken.contains(height) ? "<html>" : "#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXT-X-MAP:URI=\"mtproto:\(height)\",BYTERANGE=\"100@0\"\n\(segments)#EXT-X-ENDLIST\n"
            store(playlist, Data(text.utf8))
            store(video, bytes)
            return [video, playlist]
        })
    }

    static let bytes = Data(count: 100) + Data(repeating: 0, count: 1000) + Data(repeating: 1, count: 1000)

    func store(_ file: TelegramMediaFile, _ data: Data) {
        engine.account.postbox.mediaBox.storeResourceData(file.resource.id, data: data, synchronous: true)
    }

    func wait(_ what: String, line: UInt = #line, until done: () -> Bool) {
        let end = Date().addingTimeInterval(15)
        while !done(), Date() < end { settle(0.005) }
        XCTAssertTrue(done(), what, line: line)
    }

    func settle(_ seconds: Double = 0.1) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func makeFile(_ id: Int64, mimeType: String, size: Int64? = nil, attributes: [TelegramMediaFileAttribute], alternatives: [TelegramMediaFile] = []) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: 0, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id, size: size), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: attributes, alternativeRepresentations: alternatives)
    }

    private func openAccount() throws -> Account {
        let root = root.path
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "GalleryPlayerTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: Encryption(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: SilentServer())
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        var opened: Account?
        let disposable = (manager.transaction { transaction -> AccountRecordId in
            transaction.createRecord([.environment(AccountEnvironmentAttribute(environment: .test))])
        } |> mapToSignal { id in
            openPostbox(basePath: root + "/" + accountRecordIdPathName(id) + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                        isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction in
                    let ownId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: ownId, state: nil, invalidatedChannels: []))
                    return id
                }
            } |> take(1)
        } |> mapToSignal { id in
            accountWithId(accountManager: manager, networkArguments: network, id: id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root, beginWithTestingEnvironment: true,
                          backupData: nil, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        } |> mapToSignal { result -> Signal<Account, NoError> in
            guard case let .authorized(account) = result else { return .complete() }
            let media = account.postbox.mediaBox
            return combineLatest(media.storageBox.totalSize(), media.cacheStorageBox.totalSize()) |> map { _ in account }
        } |> take(1) |> deliverOnMainQueue).start(next: { opened = $0 })
        defer { disposable.dispose() }
        wait("the account opens") { opened != nil }
        return try XCTUnwrap(opened)
    }
}
