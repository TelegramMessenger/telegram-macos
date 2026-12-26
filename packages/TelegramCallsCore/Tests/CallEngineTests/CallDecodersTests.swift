#if !os(macOS)
import CallEngine
import CallParts
import Foundation
import IsolatedServiceChecks
import PlatformServices
import XCTest

final class CallDecodersTests: CallTestCase {
    private static let films: [(codec: CallFilm.Codec, dark: [String], light: [String])] = [
        (.h264, ["AAAAAWdCwArZBHsBEAAAAwAQAAADAUDxImSAAAAAAWjLg8sgAAABZYiED/JigACj7JycnXXXXXXXXg==", "AAAAAUGaOB3jYA==", "AAAAAUGaVAb42A=="],
         ["AAAAAWdCwArZBHsBEAAAAwAQAAADAUDxImSAAAAAAWjLg8sgAAABZYiED/JigACZZJycnXXXXXXXXg==", "AAAAAUGaOB3jYA==", "AAAAAUGaVAb42A=="]),
        (.vp8, ["sAIAnQEqQAAwAABHCIWFiJmEiAICAAaOT8zHm/FYAP7+f3QA", "EQIAARAUABgAGk/0DAAB1f/4AP7+EeAA", "EQIAARAQABgAGk/0DAAB1f/4AP7+f3QA"],
         ["sAIAnQEqQAAwAABHCIWFiJmEiAICAAaOT8zHm/FYAP78/IAA", "EQIAARAUABgAGk/0DAAB1f/4AP78LwA=", "EQIAARAQABgAGk/0DAAB1f/4AP78/IAA"]),
        (.vp9, ["gkmDQgAD8AL2ADgkHBhCAAAwYAAAE7//+1jOAAAA", "hgBAkpwASUAAA2AAAFRw", "hgBAkpwASsAAA2AAAFRw"],
         ["gkmDQgAD8AL2ADgkHBhCAAAwYAAAE7//+GoIAAAA", "hgBAkpwASUAAA2AAAFRw", "hgBAkpwASsAAA2AAAFRw"]),
        (.av1, ["EgAKCgAAAAKv95tfIAgyEBAAgADBtMppzi/PfPM1TQw=", "EgAyEjADgID9+AbRgIoooiggQgCVsA==", "EgAyEjAEAQV9+AbXAKqqqigkQgCRwA=="],
         ["EgAKCgAAAAKv95tfIAgyEBAAgADDLibrIKQ6++fUgD4=", "EgAyEjADgID9+AbRgIoooiggQgCVsA==", "EgAyEjAEAQV9+AbXAKqqqigkQgCRwA=="]),
    ]

    private final class Broadcast {
        private let group: GroupCallInstance
        private var video: CallVideo?
        private var second: Int64 = 0
        private let lock = NSLock()
        private var shown: [CallPicture.Planes] = []

        init(_ queue: DispatchQueue) {
            var configuration = GroupCallInstance.Configuration()
            configuration.audio = .external(isProcessed: true)
            group = GroupCallInstance(configuration, camera: nil, queue: queue) { _ in }
            group.setBroadcastPlaying(true)
            video = group.video("one") { [weak self] picture in
                guard let self, case let .planes(planes) = picture.pixels else { return }
                lock.withLock { self.shown.append(planes) }
            }
        }

        func show(_ codec: CallFilm.Codec, _ frames: [Data]) -> [CallPicture.Planes] {
            lock.withLock { shown = [] }
            let film = CallFilm(IsolatedWriter.write { writer in
                writer.put(codec.rawValue)
                writer.put(UInt16(64))
                writer.put(UInt16(48))
                writer.put(Array(frames.enumerated())) { $0.put(UInt32($1.offset * 300_000 / frames.count)); $0.put($1.offset == 0); $0.put($1.element) }
            })
            group.addBroadcast(film!, of: "one", at: second * 1000)
            group.playBroadcast(from: second * 1000, at: GroupCallInstance.broadcastTime + 0.1, offset: 0)
            second += 1
            Thread.sleep(forTimeInterval: 0.6)
            return lock.withLock { shown }
        }
    }

    private func bytes(_ frames: [String]) -> [Data] { frames.map { Data(base64Encoded: $0)! } }

    private func check(_ broadcast: Broadcast, _ codec: CallFilm.Codec, _ frames: [String], luma: Int, line: UInt = #line) {
        let pictures = (0 ..< 5).lazy.map { _ in broadcast.show(codec, self.bytes(frames)) }.first { $0.count == frames.count } ?? []
        XCTAssertEqual(pictures.count, frames.count, "\(codec)", line: line)
        for picture in pictures {
            XCTAssertEqual([picture.width, picture.height], [64, 48], "\(codec)", line: line)
            XCTAssertEqual(Double(picture.y.reduce(0) { $0 + Int($1) }) / Double(max(picture.y.count, 1)), Double(luma) * 219 / 255 + 16, accuracy: 3, "\(codec)", line: line)
        }
    }

    private func talk(_ version: String = "13.0.0", _ body: (Side, Side) throws -> Void) rethrows {
        let caller = Side(frequency: 440), callee = Side(frequency: 880)
        connect(version, caller, callee)
        XCTAssertTrue(hear(caller, callee), "\(caller.strength(of: 880)) \(callee.strength(of: 440))")
        try body(caller, callee)
        stop([caller, callee])
    }

    private func hear(_ caller: Side, _ callee: Side) -> Bool {
        wait(20, [caller, callee]) { caller.strength(of: 880) > 3_000 && callee.strength(of: 440) > 3_000 }
    }

    func testAStreamGoesOnWithTheNextFilmWhenTheProgramEnds() throws {
        let broadcast = Broadcast(queue), (codec, dark, light) = Self.films[1]
        XCTAssertTrue(try (0 ..< 5).contains { _ in
            check(broadcast, codec, dark, luma: 60)
            check(broadcast, codec, light, luma: 180)
            try end(.video)
            return !broadcast.show(codec, bytes(dark)).isEmpty
        })
    }

    private func end(_ media: CallMedia) throws {
        let isNoticed = expectation(description: "the app has noticed the end")
        let lease = Platform.current.isolatedService(media.helper).lease { isNoticed.fulfill() }
        XCTAssertTrue(HelperProcesses.end(try XCTUnwrap(CallDecoderProgram.running(media).first)))
        wait(for: [isNoticed], timeout: 10)
        XCTAssertTrue(wait(10, []) { media.channels.openCount == 0 })
        withExtendedLifetime(lease) {}
    }

    override func tearDown() { CallDecoderProgram.install() }

    func testEveryCodecGivesItsPicturesThroughOneProgram() throws {
        let broadcast = Broadcast(queue)
        for (codec, dark, light) in Self.films {
            check(broadcast, codec, dark, luma: 60)
            check(broadcast, codec, light, luma: 180)
        }
        XCTAssertEqual(CallDecoderProgram.running(.video).count, 1)
        XCTAssertTrue(CallDecoderProgram.running(.audio).isEmpty)
    }

    func testAFilmWithSixReferencePicturesIsShown() {
        let film = ["AAAAAWdCwArZxHsBEAAAAwAQAAADAUDxImeAAAAAAWjJoPLIAAABZYiED/JigACj7JycnXXXXXXXXg==", "AAAAAUGaOB/jYA==", "AAAAAUGaVAf42A==", "AAAAAUGadgf42A==",
                    "AAAAAUGakgH+Ng==", "AAAAAUGasoH+Ng==", "AAAAAUGawD/GwA==", "AAAAAUGa4D/GwA=="]
        check(Broadcast(queue), .h264, film, luma: 60)
    }

    func testPicturesComeBackWhenTheProgramEnds() throws {
        let broadcast = Broadcast(queue)
        for (codec, dark, light) in Self.films {
            check(broadcast, codec, dark, luma: 60)
            try end(.video)
            check(broadcast, codec, light, luma: 180)
        }
    }

    func testGoodPicturesFollowDamagedOnes() throws {
        let broadcast = Broadcast(queue)
        var random: UInt32 = 1
        for (codec, dark, light) in Self.films {
            for _ in 0 ..< 3 {
                let broken = bytes(light + dark + light + dark).map { frame -> Data in
                    var frame = frame
                    for _ in 0 ..< 4 {
                        random = random &* 1_664_525 &+ 1_013_904_223
                        frame[Int(random >> 8) % frame.count] = UInt8(truncatingIfNeeded: random)
                    }
                    return frame
                }
                _ = broadcast.show(codec, broken)
            }
            check(broadcast, codec, dark, luma: 60)
            XCTAssertEqual(CallDecoderProgram.running(.video).count, 1, "\(codec)")
        }
    }

    private func install(answer: @escaping (_ question: Data) -> Data?) {
        let helpers = HeadlessIsolatedHelpers()
        for media in CallMedia.allCases {
            helpers.handleChannels(media.helper.name) { [unowned helpers] in
                media.host { _, _ in
                    IsolatedChannel.Handlers(onMessage: { message in answer(message.body).map { message.reply?($0) } ?? helpers.crash(media.helper.name) }, onEnd: {})
                }
            }
        }
        Platform.install(Platform.headless(isolatedHelpers: helpers))
    }

    private static let samples = (0 ..< 960).map { UInt16(bitPattern: Int16(12_000 * sin(2 * .pi * 400 * Double($0) / 48_000))) }
        .reduce(into: Data()) { $0.append(contentsOf: [UInt8(truncatingIfNeeded: $1), UInt8($1 >> 8)]) }

    private func right(_ question: Data) -> Data { question.isEmpty ? Data(count: 32) : question.prefix(8) + pack([960, 960, 0, 1, 0, 0]) + Self.samples }

    private func checkOneEnd(line: UInt = #line, _ answer: @escaping (_ operation: UInt8?, _ index: Int, _ question: Data) -> Data?) {
        let lock = NSLock()
        var seen: [Data: Int] = [:], bad: Data?, sent = 0
        install { question in
            lock.withLock {
                let sound = Data(question.dropFirst(24)), index = seen[sound] ?? seen.count
                seen[sound] = index
                if bad == nil, let answer = answer(question.dropFirst(8).first, index, question) { return answer }
                bad = bad ?? sound
                if sound != bad { return self.right(question) }
                sent += 1
                return nil
            }
        }
        let caller = Side(frequency: 440), callee = Side(frequency: 880)
        connect("13.0.0", caller, callee)
        XCTAssertTrue(wait(20, [caller, callee]) { lock.withLock { sent > 0 } }, line: line)
        _ = wait(1, [caller, callee]) { false }
        XCTAssertTrue(wait(20, [caller, callee]) { caller.strength(of: 400) > 3_000 && callee.strength(of: 400) > 3_000 }, line: line)
        XCTAssertEqual(lock.withLock { sent }, 1, line: line)
        stop([caller, callee])
    }

    func testASoundThatEndsTheProgramIsNotSentAgain() {
        checkOneEnd { _, index, question in index == 24 ? nil : self.right(question) }
    }

    func testASoundWhoseCopyEndsTheProgramIsNotSentAgain() {
        checkOneEnd { operation, index, question in
            if operation == 3 { return nil }
            guard operation == 1, index > 24 else { return self.right(question) }
            return question.prefix(8) + self.pack(index < 45 ? [-1, -1, -1, 1, 0, 0] : [0, 960, 5_760, 1, 1, 0])
        }
    }

    private func pack(_ numbers: [Int32]) -> Data { numbers.reduce(into: Data()) { data, number in data.append(contentsOf: (0 ..< 4).map { UInt8(truncatingIfNeeded: number >> ($0 * 8)) }) } }

    func testAProgramThatHangsOnOneStreamIsGivenUpSoon() {
        let helpers = HeadlessIsolatedHelpers(), name = CallMedia.video.helper.name
        helpers.handleChannels(name) {
            CallMedia.video.host { _, _ in
                IsolatedChannel.Handlers(onMessage: { [self] in if $0.body.first == 1 { $0.reply?(pack([-1, -1, 0, 0, 0, 0])) } }, onEnd: {})
            }
        }
        XCTAssertTrue(wait(20, []) { CallMedia.video.channels.openCount == 0 })
        Platform.install(Platform.headless(isolatedHelpers: helpers))
        let broadcast = Broadcast(queue)
        _ = broadcast.show(.vp8, bytes(Self.films[1].dark))
        XCTAssertTrue(helpers.isRunning(name))
        _ = broadcast.show(.vp9, bytes(Self.films[2].dark))
        XCTAssertTrue(wait(6, []) { !helpers.isRunning(name) })
    }

    func testWrongAnswersAboutSoundAreRefused() {
        let samples = Self.samples, lock = NSLock()
        var opened = 0
        let answers: [(Data) -> Data] = [
            { _ in Data() },
            { _ in Data([1]) },
            { $0 },
            { _ in Data(repeating: 255, count: 32) + samples },
            { _ in self.pack([1, 1, 960, 960, 0, 1, 0, 0]) + samples },
            { $0.prefix(8) + self.pack([960, 960, 0, 1, 0, 0]) + samples.dropLast() },
            { $0.prefix(8) + self.pack([961, 960, 0, 1, 0, 0]) + samples },
            { $0.prefix(8) + self.pack([.max, 960, 0, 1, 0, 0]) + samples },
            { $0.prefix(8) + self.pack([.min, 960, 0, 1, 0, 0]) },
            { $0.prefix(8) + self.pack([960, .max, .max, 1, 1, 0]) + samples },
            { $0.prefix(8) + self.pack([960, 960, 0, 77, 0, 0]) + samples },
            { $0.prefix(8) + self.pack([4_000_000, 960, 0, 1, 0, 0]) + Data(count: 8_000_000) },
        ]
        func call(_ answer: @escaping (Data) -> Data) -> [Side] {
            install { question in
                lock.withLock { opened += question.isEmpty ? 1 : 0 }
                return question.isEmpty ? self.right(question) : answer(question)
            }
            let sides = [Side(frequency: 440), Side(frequency: 880)]
            connect("13.0.0", sides[0], sides[1])
            XCTAssertTrue(wait(20, sides) { sides.allSatisfy { $0.events.contains(.connected) } })
            return sides
        }
        for (index, answer) in answers.enumerated() {
            lock.withLock { opened = 0 }
            let sides = call(answer), enough = sides.map { $0.played + 36_000 }
            XCTAssertTrue(wait(20, sides) { zip(sides, enough).allSatisfy { $0.played >= $1 } }, "\(index)")
            XCTAssertLessThan(sides.map { $0.strength(of: 400) }.max()!, 15, "\(index)")
            XCTAssertGreaterThan(lock.withLock { opened }, 2, "\(index)")
            stop(sides)
        }
        let sides = call(right)
        XCTAssertTrue(wait(20, sides) { sides.allSatisfy { $0.strength(of: 400) > 3_000 } })
        stop(sides)
    }

    func testWrongAnswersAboutPicturesAreRefused() throws {
        func head(status: Int32 = 0, _ width: Int32 = 64, _ height: Int32 = 48, timestamp: Data, shown: Int32 = 1) -> Data { pack([status, -1, width, height]) + timestamp + pack([shown]) }
        let planes = Data(count: 64 * 48 * 3 / 2)
        let answers: [(Data) -> Data] = [
            { _ in Data() },
            { _ in Data(repeating: 255, count: 24) },
            { head(timestamp: $0) },
            { head(timestamp: $0) + planes.dropLast() },
            { head(timestamp: $0) + planes + [0] },
            { head(timestamp: Data($0.map { ~$0 })) + planes },
            { head(0, 48, timestamp: $0) },
            { head(-64, -48, timestamp: $0) + planes },
            { head(4096, 4096, timestamp: $0) + Data(count: 12 << 20) },
            { head(65_536, 65_536, timestamp: $0) },
            { head(status: 5, timestamp: $0) + planes },
            { head(status: -1, timestamp: $0) + planes },
            { head(timestamp: $0, shown: 0) + planes },
        ]
        for answer in answers {
            install { answer($0.dropFirst(16).prefix(4)) }
            XCTAssertTrue(Broadcast(queue).show(.vp8, bytes(Self.films[1].dark)).isEmpty)
        }
        install { head(timestamp: $0.dropFirst(16).prefix(4)) + planes }
        XCTAssertTrue((0 ..< 5).contains { _ in Broadcast(queue).show(.vp8, bytes(Self.films[1].dark)).count == 3 })
    }

    func testBothSidesAreHeardThroughOneProgram() {
        talk { _, _ in XCTAssertEqual(CallDecoderProgram.running(.audio).count, 1) }
    }

    func testACallGoesOnWhenTheProgramEnds() throws {
        try talk { caller, callee in
            for _ in 0 ..< 3 {
                let program = try XCTUnwrap(CallDecoderProgram.running(.audio).first)
                XCTAssertTrue(HelperProcesses.end(program))
                _ = wait(0.6, [caller, callee]) { false }
                XCTAssertTrue(hear(caller, callee), "\(caller.strength(of: 880)) \(callee.strength(of: 440))")
                XCTAssertFalse(CallDecoderProgram.running(.audio).contains(program))
            }
        }
    }

    func testSoundGoesOnWhileThePictureProgramEndsAgainAndAgain() throws {
        try talk { caller, callee in
            let program = try XCTUnwrap(CallDecoderProgram.running(.audio).first), broadcast = Broadcast(queue)
            let isDone = expectation(description: "the pictures ended")
            DispatchQueue(label: "pictures").async {
                for _ in 0 ..< 10 {
                    _ = broadcast.show(.vp8, self.bytes(Self.films[1].dark))
                    CallDecoderProgram.running(.video).forEach { _ = HelperProcesses.end($0) }
                }
                isDone.fulfill()
            }
            _ = wait(7, [caller, callee]) { false }
            wait(for: [isDone], timeout: 10)
            XCTAssertTrue(hear(caller, callee))
            XCTAssertEqual(CallDecoderProgram.running(.audio), [program])
        }
    }

    func testAProgramThatNeverAnswersAgainIsReplaced() throws {
        try talk { caller, callee in
            let program = try XCTUnwrap(CallDecoderProgram.running(.audio).first)
            XCTAssertTrue(HelperProcesses.stop(program))
            _ = wait(3, [caller, callee]) { false }
            XCTAssertTrue(hear(caller, callee), "\(caller.strength(of: 880)) \(callee.strength(of: 440))")
            XCTAssertFalse(CallDecoderProgram.running(.audio).contains(program))
        }
    }

    func testACallGoesOnWhenTheProgramIsSlow() throws {
        try talk { caller, callee in
            let program = try XCTUnwrap(CallDecoderProgram.running(.audio).first)
            for pause in [0.05, 0.3, 0.8] {
                XCTAssertTrue(HelperProcesses.stop(program))
                _ = wait(pause, [caller, callee]) { false }
                XCTAssertTrue(HelperProcesses.resume(program))
                _ = wait(0.6, [caller, callee]) { false }
                XCTAssertTrue(hear(caller, callee), "\(caller.strength(of: 880)) \(callee.strength(of: 440))")
                XCTAssertTrue(CallDecoderProgram.running(.audio).contains(program))
            }
        }
    }
}
#endif
