import PlatformServices
import SwiftSignalKit
import TelegramMediaResources
import XCTest

final class BundledAnimationTests: XCTestCase {
    private let remote = Downloads()

    override func setUp() { LocalBundleResources.install(remote) }

    private func received(_ name: String) throws -> Signal<Data, NoError> { try XCTUnwrap(LocalBundleResources.animation(named: name), name) }

    func testAnAnimationThatIsThereComesAtOnce() throws {
        remote.stored["duck"] = Data("duck".utf8)
        var data: [Data] = []
        _ = try received("duck").start(next: { data.append($0) })
        XCTAssertEqual(data, [Data("duck".utf8)])
        XCTAssertEqual(remote.asked, [])
    }

    func testAnAnimationThatIsNotThereYetComesWhenItIsDownloaded() throws {
        var data: [Data] = []
        _ = try received("police").start(next: { data.append($0) })
        XCTAssertEqual(data, [])
        remote.finished.set(.single(Data("police".utf8)))
        XCTAssertEqual(data, [Data("police".utf8)])
    }

    func testAnAnimationNobodyKnowsIsNotWaitedFor() {
        XCTAssertNil(LocalBundleResources.animation(named: "no_such_animation"))
    }

    func testTheSharedSourceFindsAnAnimationByItsName() throws {
        let source = Names()
        FrameSource.install(source)
        defer { FrameSource.install(nil) }
        LocalBundleResources.installFrames()
        remote.stored["duck"] = Data("duck".utf8)
        let resolver = try XCTUnwrap(source.resolvers["app"]), duck = try XCTUnwrap(resolver("duck"))
        var loaded: [FrameSourceLoaded?] = []
        _ = duck.load { loaded.append($0) }
        XCTAssertEqual(loaded, [FrameSourceLoaded(data: Data("duck".utf8))])
        XCTAssertTrue(duck.descriptor.tintable)
        XCTAssertNil(resolver("no_such_animation"))
    }
}

private final class Names: FrameSourceProviding {
    var resolvers: [String: (String) -> FrameSourceResolved?] = [:]

    func resolve(_ prefix: String, _ resolver: @escaping (String) -> FrameSourceResolved?) { resolvers[prefix] = resolver }
    func register(_ descriptor: FrameSourceDescriptor, load: @escaping FrameSourceLoader) -> FrameSourceRegistration? { nil }
    func open(_ key: String) {}
    func frames(_ request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32) {}
    func close(_ key: String) {}
    func attach(_ sink: FrameSourceSink?) {}
}

private final class Downloads: LocalBundleRemoteSource {
    var stored: [String: Data] = [:]
    let finished = Promise<Data>()
    private(set) var asked: [String] = []

    func verifiedData(name: String, ext: String) -> Data? { ext == "tgs" ? stored[name] : nil }

    func availableData(name: String, ext: String) -> Signal<Data, NoError>? {
        asked.append(name)
        return name == "police" && ext == "tgs" ? finished.get() : nil
    }
}
