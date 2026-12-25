import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxX11SharePictureTests: XCTestCase {
    private struct Drawable {
        var width: Int
        var height: Int
        var visual: UInt32 = 33
        var blue: UInt8 = 0
        var isReadable = true
    }

    private final class Server {
        private let lock = NSLock()
        private var seen: [[Int]] = []
        private var links = 0
        private var closed = 0
        var roots: [UInt32: Drawable] = [500: Drawable(width: 8, height: 4, blue: 100)]
        var windows: [UInt32: Drawable] = [:]
        var monitors: [(atom: UInt32, x: Int, y: Int, width: Int, height: Int)] = []
        var extensions: [String: UInt8] = ["RANDR": 140, "Composite": 142, "XFIXES": 138]
        var pointer: (x: Int, y: Int)?
        var isBigEndian = false
        var missingBytes = 0
        var depth: UInt8 = 24
        var bits: UInt8 = 32
        var pad: UInt8 = 32
        var rejectRedirect = false
        var duringRead: () -> Void = {}
        var cutsPictures = false
        var willConnect: () -> Void = {}
        var didClose: () -> Void = {}

        var requests: [[Int]] {
            lock.withLock {
                defer { seen = [] }
                return seen
            }
        }
        var connections: Int { lock.withLock { links } }

        #if os(Linux)
        func connect(screen: Int = 0) -> LinuxX11Connection? {
            willConnect()
            var ends: [Int32] = [-1, -1]
            guard socketpair(AF_UNIX, streamSocket, 0, &ends) == 0 else { return nil }
            lock.withLock { links += 1 }
            let link = LinuxDescriptor(ends[1])
            Thread.detachNewThread { [self] in
                serve(link)
                didClose()
            }
            return LinuxX11Connection(LinuxDescriptor(ends[0]), screen: screen, cookie: ([], []))
        }
        #endif

        private func word(_ value: Int) -> [UInt8] { [UInt8(value & 0xff), UInt8(value >> 8 & 0xff)] }
        private func long(_ value: UInt32) -> [UInt8] { word(Int(value & 0xffff)) + word(Int(value >> 16)) }

        #if os(Linux)
        private func serve(_ link: LinuxDescriptor) {
            func take(_ count: Int) -> [UInt8]? {
                var bytes: [UInt8] = []
                while bytes.count < count {
                    guard let next = try? link.read(upTo: count - bytes.count, for: 10) else { return nil }
                    bytes += next
                }
                return bytes
            }
            guard take(12) != nil, HandoverSocket.write(greeting, to: link) else { return }
            var sequence = 0
            while let head = take(4), let body = take((Int(head[2]) | Int(head[3]) << 8) * 4 - 4) {
                sequence += 1
                let request = LinuxX11SharePictureTests.request(head, body)
                lock.withLock { seen.append(request) }
                guard let answer = answer(request, body) else { continue }
                let isPicture = request[0] == 73 && answer[0] == 1
                let whole = Array(answer[..<2]) + word(sequence) + answer[2...]
                guard HandoverSocket.write(isPicture && cutsPictures ? Array(whole.prefix(40)) : whole, to: link), !(isPicture && cutsPictures) else { return }
            }
        }
        #endif

        private func zeros(_ count: Int) -> [UInt8] { [UInt8](repeating: 0, count: count) }

        private var greeting: [UInt8] {
            func visual(_ number: UInt32, _ masks: [UInt32]) -> [UInt8] { [long(number), [4, 8], word(256), masks.flatMap(long), long(0)].flatMap { $0 } }
            let order: UInt8 = isBigEndian ? 1 : 0
            var body: [UInt8] = zeros(16) + word(5) + word(65535)
            body += [UInt8(roots.count), 2, order, 0, 32, 32, 8, 255, 0, 0, 0, 0]
            body += [UInt8]("hello".utf8) + zeros(3)
            body += [24, bits, pad, 0, 0, 0, 0, 0, 30, 32, 32, 0, 0, 0, 0, 0]
            for (number, root) in roots.sorted(by: { $0.key < $1.key }) {
                body += long(number) + zeros(16) + word(root.width) + word(root.height)
                body += zeros(8) + long(root.visual) + [0, 0, 24, 2]
                body += [24, 0, 2, 0, 0, 0, 0, 0]
                body += visual(33, [0xff0000, 0xff00, 0xff]) + visual(34, [0xff, 0xff00, 0xff0000])
                body += [30, 0, 1, 0, 0, 0, 0, 0]
                body += visual(35, [0x3ff0_0000, 0xffc00, 0x3ff])
            }
            return [[1, 0], word(11), word(0), word(body.count / 4), body].flatMap { $0 }
        }

        private func reply(_ detail: UInt8, _ fields: [UInt8], _ more: [UInt8] = []) -> [UInt8] {
            [[1, detail], long(UInt32(more.count / 4)), fields, zeros(24 - fields.count), more].flatMap { $0 }
        }

        private func answer(_ request: [Int], _ body: [UInt8]) -> [UInt8]? {
            let failure: [UInt8] = [0, 9] + [UInt8](repeating: 0, count: 28)
            switch request[0] {
            case 98:
                let opcode = extensions[String(decoding: body.dropFirst(4).prefix(Int(body[0])), as: UTF8.self)]
                return reply(0, [opcode == nil ? 0 : 1, opcode ?? 0])
            case 140 where request[1] == 0: return reply(0, long(1) + long(6))
            case 140:
                let list: [UInt8] = monitors.flatMap { monitor -> [UInt8] in
                    let area: [UInt8] = [monitor.x, monitor.y, monitor.width, monitor.height].flatMap(word)
                    return long(monitor.atom) + [0, 1, 0, 0] + area + zeros(8)
                }
                return reply(0, long(0) + long(UInt32(monitors.count)), list)
            case 142: return request[1] == 0 ? reply(0, long(0) + long(4)) : (rejectRedirect ? failure : nil)
            case 17: return reply(0, word(2), [68, 80, 0, 0])
            case 38: return reply(pointer == nil ? 0 : 1, zeros(12) + word(pointer?.x ?? 0) + word(pointer?.y ?? 0))
            case 138: return request[1] == 0 ? reply(0, long(4)) : reply(0, long(0) + [2, 1, 1, 0].flatMap(word), [1, 2, 3, 255, 4, 5, 6, 255])
            case 14:
                guard let window = windows[UInt32(request[2])] else { return failure }
                return reply(24, long(500) + zeros(4) + word(window.width) + word(window.height))
            case 73:
                let (x, y, width, height) = (request[3], request[4], request[5], request[6])
                guard let drawable = roots[UInt32(request[2])] ?? windows[UInt32(request[2])], drawable.isReadable,
                      x + width <= drawable.width, y + height <= drawable.height else { return failure }
                let rows: [UInt8] = (y ..< y + height).flatMap { row -> [UInt8] in
                    guard width <= 64 else { return [UInt8](repeating: drawable.blue, count: width * 4) }
                    return (x ..< x + width).flatMap { column -> [UInt8] in [drawable.blue, UInt8(row & 0xff), UInt8(column & 0xff), 0] }
                }
                duringRead()
                return reply(depth, long(drawable.visual), rows.dropLast(missingBytes))
            default: return failure
            }
        }
    }

    private static func request(_ head: [UInt8], _ body: [UInt8]) -> [Int] {
        func word(_ offset: Int) -> Int { Int(body[offset]) | Int(body[offset + 1]) << 8 }
        switch head[0] {
        case 14: return [14, 0, word(0) | word(2) << 16]
        case 73: return [73, Int(head[1]), word(0) | word(2) << 16, word(4), word(6), word(8), word(10)]
        case 142 where head[1] == 1: return [142, 1, word(0) | word(2) << 16, Int(body[4])]
        default: return [Int(head[0]), Int(head[1])]
        }
    }

    private final class Surface: PlatformVideoSurface {
        var didShow: (PlatformVideoFrame) -> Void = { _ in }
        func show(_ frame: PlatformVideoFrame) { didShow(frame) }
        func clear() {}
    }

    private let server = Server()
    private var settings = PlatformSharePreviewSettings(maximumWidth: 270, maximumHeight: 180, framesPerSecond: 0.5, showsCursor: false)

    private func picture(_ blue: UInt8, _ columns: Range<UInt8>, _ rows: Range<UInt8>) -> LinuxX11SharePicture {
        LinuxX11SharePicture(width: columns.count, height: rows.count, bgrx: rows.flatMap { row in columns.flatMap { [blue, row, $0, 0] } })
    }

    #if os(Linux)
    private func pictures(of kind: PlatformShareSource.Kind, _ number: UInt32) -> () -> LinuxX11SharePicture? {
        LinuxX11ShareServer { [server] in server.connect() }.pictures(of: (kind, number), settings)
    }

    func testALockedScreenStopsReadsUntilUnlock() {
        let previous = Platform.current
        defer { Platform.install(previous) }
        let bus = FakeSessionBus()
        let workspace = PortalWorkspace(bus: WorkspaceBus(), base: previous.workspace, sessionEvents: DesktopSessionEvents(bus: bus, deliver: { $0() }))
        Platform.install(Platform.headless(workspace: workspace))
        server.monitors = [(101, 0, 0, 5, 4)]
        let next = pictures(of: .screen, 101)
        XCTAssertNotNil(next())
        XCTAssertFalse(server.requests.isEmpty)
        bus.emit(.locked(true))
        XCTAssertNil(next())
        XCTAssertTrue(server.requests.isEmpty)
        bus.emit(.locked(false))
        XCTAssertNotNil(next())
        XCTAssertEqual(server.connections, 2)
        server.duringRead = { bus.emit(.locked(true)) }
        XCTAssertNil(next())
    }

    func testAScreenIsReadAtItsPlaceOnTheRoot() {
        server.monitors = [(101, 0, 0, 5, 4), (202, 5, 1, 3, 2)]
        let next = pictures(of: .screen, 202)
        XCTAssertEqual(next(), picture(100, 5 ..< 8, 1 ..< 3))
        XCTAssertEqual(server.requests.last, [73, 2, 500, 5, 1, 3, 2])
        server.monitors = [(202, 0, 2, 8, 2)]
        XCTAssertEqual(next(), picture(100, 0 ..< 8, 2 ..< 4))
        server.monitors = [(101, 0, 0, 5, 4)]
        XCTAssertNil(next())
        server.extensions["RANDR"] = nil
        XCTAssertNil(next())
        XCTAssertEqual(pictures(of: .screen, 0)(), picture(100, 0 ..< 8, 0 ..< 4))
        XCTAssertEqual(server.connections, 2)
    }

    func testEachScreenOfTheServerHasItsOwnRoot() {
        server.roots[600] = Drawable(width: 3, height: 2, blue: 60)
        let system = LinuxX11ShareServer { [server] in server.connect(screen: 1) }
        XCTAssertEqual(system.read().monitors.map(\.monitor.geometry), [])
        server.extensions["RANDR"] = nil
        XCTAssertEqual(system.read().monitors.map(\.monitor.geometry), [LinuxRect(x: 0, y: 0, width: 3, height: 2)])
        XCTAssertEqual(system.pictures(of: (.screen, 0), settings)(), picture(60, 0 ..< 3, 0 ..< 2))
        XCTAssertNil(server.connect(screen: 2))
    }

    func testALargeScreenComesInSeveralAnswersOfTheAllowedSize() throws {
        server.extensions["RANDR"] = nil
        server.roots = [500: Drawable(width: 1600, height: 1000, blue: 90)]
        let picture = try XCTUnwrap(pictures(of: .screen, 0)())
        XCTAssertEqual([picture.width, picture.height], [270, 168])
        XCTAssertEqual(picture.bgrx, [UInt8](repeating: 90, count: 270 * 168 * 4))
        let read = server.requests.filter { $0[0] == 73 }
        XCTAssertEqual(read.count, 2)
        XCTAssertEqual(read.map { $0[6] }.reduce(0, +), 1000)
        XCTAssertLessThanOrEqual(try XCTUnwrap(read.map { $0[5] * $0[6] * 4 }.max()), 4 << 20)
    }

    func testThePointerIsDrawnWhereItsHotSpotIsWhenAsked() {
        server.monitors = [(202, 5, 1, 3, 2)]
        server.pointer = (7, 2)
        let plain = picture(100, 5 ..< 8, 1 ..< 3)
        XCTAssertEqual(pictures(of: .screen, 202)(), plain)
        XCTAssertFalse(server.requests.contains { [38, 138].contains($0[0]) })
        settings.showsCursor = true
        let next = pictures(of: .screen, 202)
        var pointed = plain
        pointed.bgrx.replaceSubrange(16..., with: [1, 2, 3, 0, 4, 5, 6, 0])
        XCTAssertEqual(next(), pointed)
        server.windows[7] = Drawable(width: 3, height: 3, blue: 9)
        server.pointer = (65535, 0)
        var own = picture(9, 0 ..< 3, 0 ..< 3)
        XCTAssertEqual(pictures(of: .window, 7)(), own)
        server.pointer = (1, 1)
        own.bgrx.replaceSubrange(12 ..< 20, with: [1, 2, 3, 0, 4, 5, 6, 0])
        XCTAssertEqual(pictures(of: .window, 7)(), own)
        server.pointer = nil
        XCTAssertEqual(next(), plain)
        server.pointer = (7, 2)
        server.extensions["XFIXES"] = nil
        XCTAssertEqual(next(), plain)
    }

    func testAWindowIsKeptWholeFromTheFirstPictureOn() {
        server.windows[7] = Drawable(width: 3, height: 2, blue: 9)
        let next = pictures(of: .window, 7)
        XCTAssertEqual(server.connections, 0)
        XCTAssertEqual(next(), picture(9, 0 ..< 3, 0 ..< 2))
        XCTAssertEqual(server.requests, [[98, 0], [142, 0], [142, 1, 7, 0], [14, 0, 7], [73, 2, 7, 0, 0, 3, 2], [14, 0, 7]])
        server.windows[7]?.width = 2
        XCTAssertEqual(next(), picture(9, 0 ..< 2, 0 ..< 2))
        XCTAssertEqual(server.requests, [[14, 0, 7], [73, 2, 7, 0, 0, 2, 2], [14, 0, 7]])
        server.windows[7] = nil
        XCTAssertNil(next())
        XCTAssertEqual(server.requests, [[14, 0, 7]])
        server.windows[7] = Drawable(width: 1, height: 1, blue: 8)
        XCTAssertEqual(next(), picture(8, 0 ..< 1, 0 ..< 1))
        XCTAssertEqual(server.requests.map { $0[0] }, [98, 142, 142, 14, 73, 14])
        XCTAssertEqual(server.connections, 1)
    }

    func testUnsupportedFormatsAndFailedRedirectionGiveNoImage() {
        server.windows[7] = Drawable(width: 3, height: 2)
        server.rejectRedirect = true
        XCTAssertNil(pictures(of: .window, 7)())
        XCTAssertFalse(server.requests.contains { $0[0] == 73 })
        server.rejectRedirect = false
        for depth: UInt8 in [16, 30] {
            server.depth = depth
            XCTAssertNil(pictures(of: .window, 7)())
        }
        server.depth = 24
        server.bits = 24
        XCTAssertNil(pictures(of: .window, 7)())
        server.bits = 32
        server.pad = 64
        XCTAssertNil(pictures(of: .window, 7)())
    }

    func testAWindowThatGrowsOrClosesDuringTheReadGivesNoImage() {
        server.windows[7] = Drawable(width: 3, height: 2)
        let next = pictures(of: .window, 7)
        server.duringRead = { [server] in server.windows[7]?.width = 4 }
        XCTAssertNil(next())
        server.duringRead = { [server] in server.windows[7] = nil }
        XCTAssertNil(next())
        server.duringRead = {}
    }

    func testClosingThePickerDuringAReadStopsBeforeTheNextStrip() throws {
        server.extensions["RANDR"] = nil
        server.roots = [500: Drawable(width: 1600, height: 1000)]
        let surface = Surface(), closed = expectation(description: "The connection is closed")
        var tick: (() -> Void)?
        let sharing = LinuxX11ScreenSharing(system: LinuxX11ShareServer { [server] in server.connect() },
            makeSurface: { (NSObject(), surface) }, takePictures: { _, action in
                tick = action
                return PlatformBlockObservation { tick = nil }
            })
        let preview = try XCTUnwrap(sharing.preview(of: "desktop_capturer_screen_0", settings))
        server.duringRead = { [weak preview] in preview?.setRunning(false) }
        server.didClose = { closed.fulfill() }
        surface.didShow = { _ in XCTFail("Frame after stop") }
        preview.setRunning(true)
        tick?()
        wait(for: [closed], timeout: 10)
        XCTAssertEqual(server.requests.filter { $0[0] == 73 }.count, 1)
    }

    func testAPictureThatCannotBeReadIsLeftOut() {
        let whole = Drawable(width: 3, height: 2, blue: 9)
        server.windows[7] = whole
        let next = pictures(of: .window, 7)
        func missing(_ change: () -> Void, line: UInt = #line) {
            change()
            XCTAssertNil(next(), line: line)
            (server.windows[7], server.missingBytes) = (whole, 0)
            XCTAssertEqual(next(), picture(9, 0 ..< 3, 0 ..< 2), line: line)
        }
        missing { server.windows[7]?.isReadable = false }
        missing { server.windows[7]?.visual = 34 }
        missing { server.windows[7]?.visual = 35 }
        missing { server.windows[7]?.visual = 0 }
        missing { server.missingBytes = 4 }
        XCTAssertEqual(server.connections, 1)
        server.extensions["Composite"] = nil
        XCTAssertNil(pictures(of: .window, 7)())
        server.extensions["Composite"] = 142
        server.isBigEndian = true
        XCTAssertNil(pictures(of: .window, 7)())
    }

    func testABrokenConnectionIsOpenedAgain() {
        server.windows[7] = Drawable(width: 3, height: 2, blue: 9)
        server.cutsPictures = true
        let next = pictures(of: .window, 7)
        XCTAssertNil(next())
        server.cutsPictures = false
        XCTAssertEqual(next(), picture(9, 0 ..< 3, 0 ..< 2))
        XCTAssertEqual(server.connections, 2)
    }

    func testAPreviewReadsOffTheMainThreadAndClosesItsConnection() throws {
        let surface = Surface(), shown = expectation(description: "A picture is shown"), closed = expectation(description: "The connection is closed")
        server.windows[7] = Drawable(width: 540, height: 540, blue: 9)
        server.willConnect = { XCTAssertFalse(Thread.isMainThread) }
        server.didClose = { closed.fulfill() }
        surface.didShow = {
            XCTAssertEqual([$0.width, $0.height], [180, 180])
            shown.fulfill()
        }
        let sharing = LinuxX11ScreenSharing(system: LinuxX11ShareServer { [server] in server.connect() }, makeSurface: { (NSObject(), surface) })
        let preview = try XCTUnwrap(sharing.preview(of: "desktop_capturer_window_7", settings))
        XCTAssertEqual(server.connections, 0)
        preview.setRunning(true)
        wait(for: [shown], timeout: 10)
        preview.setRunning(false)
        wait(for: [closed], timeout: 10)
        XCTAssertEqual(server.connections, 1)
    }
    #endif
}
