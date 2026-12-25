import AppWiring
import Foundation
import Glibc
import InputDataUI
import IsolatedProcess
import LinuxServices
import LocalAnimations
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import LottiePlayer
import PlatformServices
import TelegramStart
import XCTest

private final class RecordingBackend: IsolatedBackend {
    private let directory: URL
    private let lock = NSLock()
    private var frames = 0
    private var started = 0

    init(_ directory: URL) { self.directory = directory }

    var launches: Int { lock.withLock { started } }
    var sent: Int { lock.withLock { frames } }

    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        let link = try ProcessIsolatedBackend(directory: directory).launch(helper, events: events)
        lock.withLock { started += 1 }
        return Connection(link) { [self] in lock.withLock { frames += 1 } }
    }

    private final class Connection: IsolatedConnection {
        private let link: IsolatedConnection
        private let record: () -> Void

        init(_ link: IsolatedConnection, record: @escaping () -> Void) {
            self.link = link
            self.record = record
        }

        func send(_ frame: Data) {
            record()
            link.send(frame)
        }

        func terminate() { link.terminate() }
    }
}

private final class DrawerFrames {
    private let data: Data
    private var cache: [[Int]: [[UInt8]: Int]] = [:]

    init(_ data: Data) { self.data = data }

    private func draw(width: Int, height: Int, bytesPerRow: Int) -> [[UInt8]: Int]? {
        guard let renderer = LottieRemoteHooks.makeRenderer(data) else { return nil }
        var known: [[UInt8]: Int] = [:]
        for index in renderer.startFrame() ..< renderer.endFrame() {
            var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
            guard renderer.renderFrameWaiting(with: index, pixels: &pixels, width: Int32(width), height: Int32(height), bytesPerRow: Int32(bytesPerRow), timeout: 10) else { return nil }
            if known[pixels] == nil { known[pixels] = Int(index) }
        }
        return known
    }

    func index(of image: LoomPixelImage) throws -> Int? {
        let shape = [image.width, image.height, image.bytesPerRow]
        if cache[shape] == nil {
            var known: [[UInt8]: Int]?
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                known = self.draw(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow)
                done.signal()
            }
            done.wait()
            cache[shape] = try XCTUnwrap(known)
        }
        return cache[shape]?[Array(image.pixels.prefix(image.bytesPerRow * image.height))]
    }
}

final class LottieHooksTests: XCTestCase {
    private static let programs = Bundle.main.bundleURL
    private static let animations = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/tgs").standardizedFileURL

    private var previousPlatform: PlatformServicing?
    private var previousRenderer: ((Data, PlatformColor?, Int32?) -> LottieRendererBridge?)?
    private var backend = RecordingBackend(LottieHooksTests.programs)
    private var earlier: Set<pid_t> = []
    private var window: LoomViewWindow?
    private var view: LoomView?
    private let screenScale = SimpleLayer.screenScale
    private var longestTurn = 0.0

    override func setUp() {
        super.setUp()
        previousPlatform = Platform.current
        previousRenderer = makeLottieRenderer
        earlier = Set(helpers())
        use(Self.programs)
    }

    override func tearDown() {
        view?.removeFromSuperview()
        (view, window) = (nil, nil)
        makeLottieRenderer = previousRenderer
        previousPlatform.map(Platform.install)
        SimpleLayer.screenScale = screenScale
        super.tearDown()
    }

    private func use(_ directory: URL) {
        backend = RecordingBackend(directory)
        Platform.install(Platform.headless(isolatedHelpers: backend))
        LottieRemoteHooks.install()
    }

    private func file(_ name: String) -> URL { Self.animations.appendingPathComponent(name + ".tgs") }

    private func tgs(_ name: String) throws -> Data { try Data(contentsOf: file(name)) }

    private func helpers() -> [pid_t] {
        let tasks = (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? []
        let children = tasks.flatMap { ((try? String(contentsOfFile: "/proc/self/task/\($0)/children", encoding: .utf8)) ?? "").split(separator: " ").compactMap { pid_t($0) } }
        return children.filter { !earlier.contains($0) && (try? String(contentsOfFile: "/proc/\($0)/comm", encoding: .utf8)) == String(IsolatedHelper.lottieRender.name.prefix(15)) + "\n" }
    }

    private func residentMegabytes(_ process: pid_t) -> Int {
        let status = (try? String(contentsOfFile: "/proc/\(process)/status", encoding: .utf8)) ?? ""
        let line = status.split(separator: "\n").first { $0.hasPrefix("VmRSS:") }
        return line.flatMap { Int($0.split(separator: " ").dropFirst().first ?? "") }.map { $0 / 1024 } ?? 0
    }

    private func sticker(_ data: Data, loops: Bool = true, colors: @escaping () -> [LottieColor] = { [] }) -> LottieLoomLayer {
        LottieLoomLayer(name: "hooks-\(UUID().uuidString)", data: data, loops: loops, colors: colors)
    }

    private func host(_ stickers: [LottieLoomLayer], side: Int = 100, scale: CGFloat = 1) throws {
        let window = LoomViewWindow(size: CGSize(width: CGFloat(side) * 2, height: CGFloat(side * stickers.count)))
        window.backingScaleFactor = scale
        let items = stickers.indices.map { "Media(\"sticker\($0)\").frame(width: \(side), height: \(side))" }.joined(separator: " ")
        let view = LoomView(
            document: try LoomCompiler.compile("VStack(alignment: .leading, spacing: 0) { \(items) }"),
            context: LoomUIContext(theme: .light, localize: { $0 }),
            frame: window.root.bounds,
            layers: { element in Int(element.style.image.dropFirst(7)).flatMap { stickers.indices.contains($0) ? stickers[$0] : nil } },
            trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        (self.window, self.view) = (window, view)
    }

    private func image(of sticker: LottieLoomLayer) -> LoomPixelImage? {
        (sticker.nativeContent as? SimpleLayer)?.sublayers?.last?.contents as? LoomPixelImage
    }

    private func run(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        var turn = Date()
        while Date() < end, !done() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
            view?.updateNow()
            longestTurn = max(longestTurn, Date().timeIntervalSince(turn))
            turn = Date()
        }
    }

    private func shown(by stickers: [LottieLoomLayer], for seconds: Double) -> [[LoomPixelImage]] {
        var seen = Array(repeating: [LoomPixelImage](), count: stickers.count)
        var last = Array(repeating: ObjectIdentifier?.none, count: stickers.count)
        run(seconds) {
            for (slot, sticker) in stickers.enumerated() {
                if let picture = image(of: sticker), ObjectIdentifier(picture) != last[slot] {
                    last[slot] = ObjectIdentifier(picture)
                    seen[slot].append(picture)
                }
            }
            return false
        }
        return seen
    }

    private func off(_ work: @escaping () -> Void) {
        let done = expectation(description: "off the main thread")
        DispatchQueue.global().async {
            work()
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
    }

    func testAStickerThroughTheHookPlaysTheFramesOfTheDrawer() throws {
        let data = try tgs("login_airplane"), reference = DrawerFrames(data)
        for (side, scale) in [(100, CGFloat(1)), (60, CGFloat(2))] {
            SimpleLayer.screenScale = scale
            let sticker = sticker(data)
            let started = Date()
            try host([sticker], side: side, scale: scale)
            run(3) { self.image(of: sticker) != nil }
            let first = Date().timeIntervalSince(started)
            print("lottie hooks: first picture after \(Int(first * 1000)) ms at scale \(scale)")
            XCTAssertLessThan(first, 3)
            let pictures = shown(by: [sticker], for: 2.5)[0]
            XCTAssertGreaterThan(pictures.count, 15, "scale \(scale)")
            XCTAssertEqual(pictures.first.map { [$0.width, $0.height] }, [side * Int(scale), side * Int(scale)])
            let indexes = try pictures.map { try reference.index(of: $0) }
            XCTAssertFalse(indexes.contains { $0 == nil }, "a picture is not a frame of the drawer at scale \(scale)")
            XCTAssertGreaterThan(Set(indexes.compactMap { $0 }).count, 10, "scale \(scale)")
            view?.removeFromSuperview()
        }
        XCTAssertEqual(helpers().count, 1)
        XCTAssertEqual(backend.launches, 1)
    }

    func testTheProgramsOwnServicesReachTheDrawer() throws {
        XCTAssertTrue(LinuxServices.install(options: LinuxServices.Options(input: WindowInput.start())))
        LottieRemoteHooks.install()
        let sticker = sticker(try tgs("menu_apps"))
        try host([sticker], side: 80)
        XCTAssertGreaterThan(shown(by: [sticker], for: 3)[0].count, 5)
        XCTAssertEqual(helpers().count, 1)
    }

    func testTwentyStickersPlayOnOneDrawerAndClosingThePageClosesThem() throws {
        let files = try ["login_airplane", "menu_bookmark", "menu_apps"].map(tgs)
        let references = files.map(DrawerFrames.init)
        let stickers = (0 ..< 20).map { sticker(files[$0 % files.count]) }
        try host(stickers, side: 40)
        let pictures = shown(by: stickers, for: 4)
        for (slot, list) in pictures.enumerated() {
            XCTAssertGreaterThan(list.count, 3, "sticker \(slot)")
            XCTAssertFalse(try list.contains { try references[slot % references.count].index(of: $0) == nil }, "sticker \(slot) shows a picture that is no frame of the drawer")
        }
        let process = try XCTUnwrap(helpers().first)
        XCTAssertEqual(helpers().count, 1)
        XCTAssertEqual(backend.launches, 1)
        print("lottie hooks: 20 stickers, \(pictures.map(\.count).reduce(0, +)) pictures in 4 s, drawer holds \(residentMegabytes(process)) MB")
        XCTAssertLessThan(residentMegabytes(process), 300)
    }

    func testClosingThePageClosesTheAnimationsInTheDrawer() throws {
        let data = try tgs("login_airplane")
        var stickers: [LottieLoomLayer]? = (0 ..< 20).map { _ in sticker(data) }
        try host(try XCTUnwrap(stickers), side: 40)
        run(0.3)
        let before = backend.sent
        view?.removeFromSuperview()
        view = nil
        window = nil
        stickers = nil
        run(6) { self.backend.sent >= before + 20 }
        XCTAssertGreaterThanOrEqual(backend.sent, before + 20)
        run(0.5)
        let settled = backend.sent
        run(0.7)
        XCTAssertEqual(backend.sent, settled)
        XCTAssertEqual(helpers().count, 1)
    }

    func testAHiddenWindowAsksForNoFrames() throws {
        let sticker = sticker(try tgs("login_airplane"))
        SimpleLayer.screenScale = 2
        try host([sticker], side: 200, scale: 2)
        let started = backend.sent
        run(0.4)
        XCTAssertGreaterThan(backend.sent, started)
        view?.playsHostedLayers = false
        run(0.4)
        let hidden = backend.sent
        XCTAssertEqual(shown(by: [sticker], for: 1.5)[0].count, 0)
        XCTAssertEqual(backend.sent, hidden)
        view?.playsHostedLayers = true
        XCTAssertGreaterThan(shown(by: [sticker], for: 2)[0].count, 5)
        XCTAssertGreaterThan(backend.sent, hidden)
    }

    func testAKilledDrawerLeavesTheWindowAliveAndTheNextStickerPlays() throws {
        let data = try tgs("login_word"), other = try tgs("menu_bookmark")
        let playing = sticker(data)
        try host([playing], side: 80)
        XCTAssertGreaterThan(shown(by: [playing], for: 1)[0].count, 5)
        let process = try XCTUnwrap(helpers().first)
        XCTAssertEqual(kill(process, SIGKILL), 0)
        longestTurn = 0
        run(1.5)
        XCTAssertLessThan(longestTurn, 0.5)
        view?.removeFromSuperview()
        let next = sticker(other)
        try host([next], side: 80)
        let pictures = shown(by: [next], for: 3)[0]
        XCTAssertGreaterThan(pictures.count, 5)
        XCTAssertEqual(backend.launches, 2)
        XCTAssertNotEqual(helpers().first, process)
    }

    func testADrawerThatIsMissingGivesNothingAndAFoundOneIsUsedAtTheNextTry() throws {
        let data = try tgs("menu_apps")
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("no-drawer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        use(empty)
        var made: LottieRendererBridge?
        let started = Date()
        off { made = makeLottieRenderer?(data, nil, nil) }
        XCTAssertNil(made)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        let silent = sticker(data)
        try host([silent], side: 80)
        XCTAssertEqual(shown(by: [silent], for: 1.5)[0].count, 0)
        XCTAssertEqual(helpers().count, 0)
        view?.removeFromSuperview()
        use(Self.programs)
        let found = sticker(data)
        try host([found], side: 80)
        XCTAssertGreaterThan(shown(by: [found], for: 3)[0].count, 5)
    }

    func testEveryIconOfAMenuIsDrawn() {
        AppHooks.install { nil }
        let icons = LocalAnimatedSticker.allCases.filter { $0.rawValue.hasPrefix("menu_") }
        XCTAssertGreaterThan(icons.count, 100)
        XCTAssertEqual(icons.filter { !LoomAppMenuHooks.hasIcon($0.rawValue) }, [])
        XCTAssertFalse(LoomAppMenuHooks.hasIcon("menu_unknown"))
        var empty: [String] = []
        let drawn = expectation(description: "icons")
        drawn.expectedFulfillmentCount = icons.count
        for icon in icons {
            LoomMediaControl.menuIcons.load(icon, color: .black, scale: 2) { picture in
                if picture?.pixels.contains(where: { $0 != 0 }) != true { empty.append(icon.rawValue) }
                drawn.fulfill()
            }
        }
        wait(for: [drawn], timeout: 120)
        XCTAssertEqual(empty, [])
    }

    func testADamagedFileGivesNothingAndTheDrawerKeepsServing() throws {
        let good = try tgs("menu_bookmark")
        let broken = [Data(good.prefix(good.count / 2)), Data("not an animation".utf8), Data(repeating: 0x1f, count: 4096), Data()]
        let warm = sticker(good)
        try host([warm], side: 80)
        XCTAssertGreaterThan(shown(by: [warm], for: 2)[0].count, 5)
        let process = try XCTUnwrap(helpers().first)
        for data in broken {
            var made: LottieRendererBridge?
            off { made = makeLottieRenderer?(data, nil, nil) }
            XCTAssertNil(made)
            let silent = sticker(data)
            view?.removeFromSuperview()
            try host([silent], side: 80)
            XCTAssertEqual(shown(by: [silent], for: 0.5)[0].count, 0)
        }
        view?.removeFromSuperview()
        let again = sticker(good)
        try host([again], side: 80)
        XCTAssertGreaterThan(shown(by: [again], for: 2)[0].count, 5)
        XCTAssertEqual(helpers(), [process])
        XCTAssertEqual(backend.launches, 1)
    }

    func testTheTintReachesTheDrawer() throws {
        let data = try tgs("menu_apps")
        let plain = sticker(data)
        let red = sticker(data, colors: { [LottieColor(keyPath: "", color: PlatformColor(red: 1, green: 0, blue: 0))] })
        let green = sticker(data, colors: { [LottieColor(keyPath: "**", color: PlatformColor(red: 0, green: 1, blue: 0))] })
        try host([plain, red, green], side: 80)
        let pictures = shown(by: [plain, red, green], for: 1.5)
        func channels(_ image: LoomPixelImage?) throws -> [Int] {
            let image = try XCTUnwrap(image)
            return stride(from: 0, to: image.bytesPerRow * image.height, by: 4).reduce(into: [0, 0, 0]) { sum, offset in
                guard image.pixels[offset + 3] > 200 else { return }
                for channel in 0 ..< 3 { sum[channel] += Int(image.pixels[offset + channel]) }
            }
        }
        let untinted = try channels(pictures[0].last), first = try channels(pictures[1].last), second = try channels(pictures[2].last)
        XCTAssertGreaterThan(first[2], 10 * (first[0] + first[1]), "\(first)")
        XCTAssertGreaterThan(second[1], 10 * (second[0] + second[2]), "\(second)")
        XCTAssertLessThan(untinted[2], first[2])
        XCTAssertLessThan(untinted[1], second[1])
    }
}
