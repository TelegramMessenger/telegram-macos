import BoundedMemory
import Foundation
import XCTest
import MediaDecodeSession
import MediaDecodeValidation

final class MediaDecodeSessionTests: XCTestCase {
    static let losslessVP9 = "GkXfo59ChoEBQveBAULygQRC84EIQoKEd2VibUKHgQJChYECGFOAZwEAAAAAAASjEU2bdLpNu4tTq4QVSalmU6yBoU27i1OrhBZUrmtTrIHGTbuMU6uEElTDZ1OsggEMTbuMU6uEHFO7a1OsggR67AEAAAAAAABZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSalmoCrXsYMPQkBNgIRMYXZmV0GETGF2ZkSJiECPQAAAAAAAFlSua8GuAQAAAAAAADjXgQFzxYgAAAAAAAAAAZyBACK1nIN1bmSIgQCGhVZfVlA5g4EBI+ODhAX14QDgibCBELqBEJqBAhJUw2fUc3PRY8CLY8WIAAAAAAAAAAFnyJxFo4dFTkNPREVSRIePTGF2YyBsaWJ2cHgtdnA5Z8ihRaOIRFVSQVRJT05Eh5MwMDowMDowMS4wMDAwMDAwMDAAH0O2dUMP54EAo8yBAACAgkmDQgAA8AD2ADgkHBgAAAAgAAB55fH///7QqZIl65Z2481067X1hv////2fk/////5fkJRYMTkznHESREDW0t6yzLVTQHYAo8iBAGQAhgBAkvABAAAACAAAbP8////0DTJEvXLO3Hmun+SmV1xD/////sDh/////ybYefUVGFvktBhsfn+SmV1xn/oAi5MhgoCjyIEAyACGAECS8AEAAAAIAABs/z///+9pdrAeA4cKYGif6AIuTIN////+sFv////+OfDz6iowt8loMNj8/yUyuuM/9AEXJkMFAKPIgQEsAIYAQJLwAQAAAAgAAGz/P///5Xk40HinHUVGFv++kjF16f////08V/////xJIefUVGFvktBhsfn+SmV1xn/oAi5MhgoAo8aBAZAAhgBAkvABAAAACAAAVy0f///h38EH8MpZqe2wryHSadFfw9/7R18/VBS////0UVB////4McKJ/aOvn6vz7R18/VAAo8qBAfSAgkmDQgAA8AD2ADgkHBgAAAAgAAB55fH/6xsqs60R2rE5M6lL7Nv////zo9/////vj4SiwYnJnOOIkiIGtpb1lmWqmgOwAKPFgQJYAIYAQJLwAQAAAAgAAFctH//xoqrT1ojtWJyZzjiJoXrhg8fzLetWODD////mGqD////upAUT+0dfP1fn2jr5+qAAo8aBArwAhgBAkvABAAAACAAAVy0f///lhKq09aI7Vicmc44iaF64YPH8y3rVjgw////5P+g////7aQKJ/aOvn6vz7R18/VAAo8aBAyAAhgBAkvABAAAACAAAVy0f///0GVRO/B2+S0GLO3HmunRX8Pf+0dfP1QUv///8ePQf///9kCFE/tHXz9X59o6+fqgAo/OBA4QAhgBAkvABAAAACAAAbP8////v+qWgbiSnRX8Pf+0dfP1S/////idL/////Whh59RUYW+S0GGx+f5KZXXGf+gCLkyCgr///xpfoWXZTP2z/9sRfjIXI9LvQx///9A/9lM8Dl/GQv9AA/swfcpX2U0AHFO7a6S7j7OBALeK94EB8YIBZfCBA7uRs4IB9LeL94EB8YIBZfCCAXc="
    private static let everySecondPictureUnreferenced = "GkXfo6NChoEBQveBAULygQRC84EIQoKIbWF0cm9za2FCh4EEQoWBAhhTgGcBAAAAAAAEzRFNm3TAv4TXyItUTbuLU6uEFUmpZlOsgaFNu4tTq4QWVK5rU6yBzE27jFOrhBJUw2dTrIIBXk27jFOrhBxTu2tTrIIEsewBAAAAAAAAUwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFUmpZqa/hMaz2foq17GDD0JATYCETGF2ZldBhExhdmZEiYhAr0AAAAAAABZUrmtAjL+Ej/m5C64BAAAAAAAAfdeBAXPFiAAAAAAAAAABnIEAIrWcg3VuZIiBAIaPVl9NUEVHNC9JU08vQVZDg4EBI+ODhAX14QDgibCBELqBEJqBAlXugQDsAQAAAAAAAAIAAGOiqQFkAAr/4QAVZ2QACqzt7ARAAAADAEAAAAUDxIlOAQAFaM6yyLD9+PgAElTDZ9e/hOotzzFzc85jwItjxYgAAAAAAAAAAWfImUWjh0VOQ09ERVJEh4xMYXZjIGxpYngyNjRnyKFFo4hEVVJBVElPTkSHkzAwOjAwOjA0LjAwMDAwMDAwMAAfQ7Z1QvG/hLz4wF3ngQCjkoEAAIAAAAAKZYiEBcmKAAIb+KOVgQDIAAAAAA1BmigEfxmKfFPinxT8o46BAGQAAAAABgGeRAM6gKOVgQGQAAAAAA1BmlAEfxmKfFPinxT8o46BASwAAAAABgGebAM6gKOVgQJYAAAAAA1BmngEfxmKfFPinxT8o46BAfQAAAAABgGelAM6gKOVgQMgAAAAAA1BmoAEfxmKfFPinxT8o46BArwAAAAABgGevAM6gKOVgQPoAAAAAA1BmqgEfxmKfFPinxT8o46BA4QAAAAABgGexAM6gKOVgQSwAAAAAA1BmtAEfxmKfFPinxT8o46BBEwAAAAABgGe7AM6gKOVgQV4AAAAAA1BmvgEfxmKfFPinxT8o46BBRQAAAAABgGfFAM6gKOVgQZAAAAAAA1BmwAEfxmKfFPinxT8o46BBdwAAAAABgGfPAM6gKOTgQcIAAAAAAtBmygEeb8PRQAD/6OOgQakAAAAAAYBn0QDOoCjk4EH0AAAAAALQZtQBHm/D0UAAz+jjoEHbAAAAAAGAZ9sAzqAo5OBCJgAAAAAC0GbeAR5vw9FAAJ/o46BCDQAAAAABgGflAM6gKOSgQlgAAAAAApBm4AEeb8PRQB+o46BCPwAAAAABgGfvAM6gKOSgQooAAAAAApBm6gEeb8PRR+Ao46BCcQAAAAABgGfxAM6gKOOgQrwAAAAAAZBm9AEeJ+jjoEKjAAAAAAGAZ/sAzqAo5GBC7gAAAAACUGb+AR5vw9FP6OOgQtUAAAAAAYBnhQDOoCjkoEMgAAAAAAKQZoABHm/D0UA/KOOgQwcAAAAAAYBnjwDOoCjk4ENSAAAAAALQZooBHm/D0UAAl+jjoEM5AAAAAAGAZ5EAzqAo5OBDhAAAAAAC0GaUAR5vw9FAAMfo46BDawAAAAABgGebAM6gKOTgQ7YAAAAAAtBmngEeb8PRQAD36OOgQ50AAAAAAYBnpQDOoCjjYEPPAAAAAAFQZqcBHUcU7trl7+EDQVfSruPs4EAt4r3gQHxggG68IEJ"
    private static let forbiddenVP8 = "GkXfo59ChoEBQveBAULygQRC84EIQoKEd2VibUKHgQJChYECGFOAZwEAAAAAAAM5EU2bdLpNu4tTq4QVSalmU6yBoU27i1OrhBZUrmtTrIHGTbuMU6uEElTDZ1OsggEMTbuMU6uEHFO7a1OsggMQ7AEAAAAAAABZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSalmoCrXsYMPQkBNgIRMYXZmV0GETGF2ZkSJiECPQAAAAAAAFlSua8GuAQAAAAAAADjXgQFzxYgAAAAAAAAAAZyBACK1nIN1bmSIgQCGhVZfVlA4g4EBI+ODhAX14QDgibCBELqBEJqBAhJUw2fQc3PNY8CLY8WIAAAAAAAAAAFnyJhFo4dFTkNPREVSRIeLTGF2YyBsaWJ2cHhnyKFFo4hEVVJBVElPTkSHkzAwOjAwOjAxLjAwMDAwMDAwMAAfQ7Z1QanngQCjy4EAAIAwAwCdASoQABAAAEcIhYWIhYSIAgICdaoD+AIM/JkvDDBcAP7//waC0A4umLUenb/z5/+ObfHNvjm3/HNv/ewX3YL7sF/rYKObgQBkAPEBAAEQMAAYDYxRtzG7kDLIAP7uZGgAo5yBAMgA0QEAARAwABgJ09G3MbuQAgD+7iK3764Ao5uBASwAsQEABRAwABgAMCgYL+iNEP76g8keMuCjm4EBkACxAQAFEDAAGAAwKC/0AAQA/u4it++uAKOZgQH0ANEBAAUQMAAYDYxRtzG7kAIA/u4gAKOcgQJYANEBAAUQMAAYCdPRtzG7kAIA/u4it++uAKOdgQK8ALEBAAUQEBRgAMCgv9AAEAD+9H1UrOWLtQCjmYEDIADRAQAFEDAAGA2MUbcxu5ACAP7uIACj74EDhIBQAwCdASoQABAAAQcIhYWIhYSIBgICdaoD+AIM/JkxNwC4bcD+/sWbNwsRMkIEfG2R9/j/4g/iP+J/59r/5x3/5NvOeLn/0uUTp+lnT/GO3/q0H//+bh1lXI/2Af/MEr8g3ah/8btxhvvQABxTu2uku4+zgQC3iveBAfGCAWHwgQO7kbOCA4S3i/eBAfGCAWHwggE4"
    private static let forbiddenIVF = "REtJRgAAIABWUDkwEAAQAAoAAAABAAAAAQAAAAAAAABIAAAAAAAAAAAAAACCSYNCAADwAPYAOCQcGAAAACAAAHnl8f///tCpkiXrlnbjzXTrtfWG/////Z+T/////l+QlFgxOTOccRJEQNbS3rLMtVNAdgA="
    private static let side = 16
    private static let frameCount = 10

    struct Picture: Equatable {
        let pts: Int64
        let luma: [UInt8]
        let chroma: [UInt8]
    }

    static let pictures: [Picture] = (0 ..< frameCount).map { (index: Int) -> Picture in
        var luma = [UInt8](repeating: 0, count: side * side)
        for offset in 0 ..< luma.count {
            let position = offset % side + (offset / side) * 2
            luma[offset] = UInt8((16 + index * 20 + position) % 236)
        }
        var chroma = [UInt8]()
        chroma.reserveCapacity(side * side / 2)
        for _ in 0 ..< side * side / 4 {
            chroma.append(UInt8(90 + index))
            chroma.append(UInt8(160 - index))
        }
        return Picture(pts: Int64(index) * 100, luma: luma, chroma: chroma)
    }

    private func fixture(_ base64: String) throws -> Data {
        return try XCTUnwrap(Data(base64Encoded: base64))
    }

    private final class Input {
        let data: Data
        init(_ data: Data) { self.data = data }
    }
    private static let inputs = CallbackContexts<Input>()

    static func withSession<T>(_ data: Data, _ options: MDSessionOptions, _ body: (OpaquePointer?) throws -> T) throws -> T {
        let token = inputs.register(Input(data))
        defer { inputs.remove(token) }
        var options = options
        let session = MDSessionOpenInput(MDSessionContext(token), Int64(data.count), { context, offset, sink, count in
            guard let bytes = (MediaDecodeSessionTests.inputs.value(MDSessionToken(context))?.data.dropFirst(Int(offset)).prefix(Int(count))).map(Array.init) else { return -1 }
            return MDInputSinkWriteBytes(sink, bytes, Int64(bytes.count), 0, Int32(bytes.count))
        }, &options)
        defer { MDSessionClose(session) }
        return try body(session)
    }

    private func withSession<T>(_ data: Data, video: Bool = true, _ body: (OpaquePointer?) throws -> T) throws -> T {
        var options = MDSessionOptions()
        options.video = video
        return try Self.withSession(data, options, body)
    }

    private func readPicture(_ session: OpaquePointer) throws -> (status: Int, picture: Picture?) {
        var frame = MDSessionFrame()
        let status = Int(MDSessionRead(session, &frame))
        guard status == Int(MDDecodeFrame) else { return (status, nil) }
        XCTAssertEqual([frame.width, frame.height, frame.layout.planeCount, frame.timescale], [16, 16, 2, 1000])
        XCTAssertEqual(frame.duration, 100)
        XCTAssertFalse(frame.fullRange || frame.hardwareAccelerated || frame.layout.alpha || frame.layout.tenBit)
        var luma = [UInt8](repeating: 0, count: Self.side * Self.side)
        var chroma = [UInt8](repeating: 0, count: Self.side * Self.side / 2)
        XCTAssertTrue(MDSessionCopyPlane(session, 0, &luma, Self.side, luma.count))
        XCTAssertTrue(MDSessionCopyPlane(session, 1, &chroma, Self.side, chroma.count))
        return (status, Picture(pts: frame.pts, luma: luma, chroma: chroma))
    }

    private func readAll(_ session: OpaquePointer) throws -> (status: Int, pictures: [Picture]) {
        var pictures: [Picture] = []
        while pictures.count <= Self.frameCount {
            let next = try readPicture(session)
            guard let picture = next.picture else { return (next.status, pictures) }
            pictures.append(picture)
        }
        return (Int(MDDecodeFrame), pictures)
    }

    func testLosslessClipHasExactFramesTimestampsAndPixels() throws {
        try withSession(fixture(Self.losslessVP9)) { session in
            let session = try XCTUnwrap(session)
            let info = MDSessionGetInfo(session)
            XCTAssertEqual([info.width, info.height, info.sampleRate, info.channels], [16, 16, 0, 0])
            XCTAssertEqual(Double(info.duration) / Double(info.durationTimescale), 1)
            XCTAssertEqual(info.frameRate, 10)
            let result = try readAll(session)
            XCTAssertEqual(result.status, Int(MDDecodeEnd))
            XCTAssertEqual(result.pictures, Self.pictures)
        }
    }

    func testSeekStartsAtThePictureShownAtTheTime() throws {
        try withSession(fixture(Self.losslessVP9)) { session in
            let session = try XCTUnwrap(session)
            for (milliseconds, first) in [(999, 9), (700, 7), (500, 5), (499, 4), (0, 0)] {
                XCTAssertTrue(MDSessionSeek(session, Int64(milliseconds), 1000))
                XCTAssertEqual(try readAll(session).pictures, Array(Self.pictures[first...]), "\(milliseconds) ms")
            }
        }
    }

    func testALongSeekReturnsAPictureAfterEverySixteenItSkips() throws {
        try withSession(fixture(Self.everySecondPictureUnreferenced)) { session in
            let session = try XCTUnwrap(session)
            for (milliseconds, early) in [(0, []), (1700, []), (3900, [3200]), (4000, [3200])] as [(Int64, [Int64])] {
                XCTAssertTrue(MDSessionSeek(session, milliseconds, 1000))
                var frame = MDSessionFrame(), times: [Int64] = []
                while MDSessionRead(session, &frame) == Int32(MDDecodeFrame) { times.append(frame.pts) }
                XCTAssertEqual(times, early + Array(stride(from: milliseconds, to: 4000, by: 100)), "\(milliseconds) ms")
            }
        }
    }

    func testSeekOutsideTheClip() throws {
        try withSession(fixture(Self.losslessVP9)) { session in
            let session = try XCTUnwrap(session)
            XCTAssertFalse(MDSessionSeek(session, -1, 1000))
            XCTAssertFalse(MDSessionSeek(session, 0, 0))
            XCTAssertFalse(MDSessionSeek(session, 0, -1))
            XCTAssertFalse(MDSessionSeek(session, Int64.max, 1))
            XCTAssertEqual(try readPicture(session).picture, Self.pictures[0])
            XCTAssertTrue(MDSessionSeek(session, 3600, 1))
            XCTAssertEqual(try readAll(session).pictures, [])
        }
    }

    func testTruncatedClipReturnsOnlyWholeFrames() throws {
        let data = try fixture(Self.losslessVP9)
        for count in [1, 40, 300] {
            try withSession(data.prefix(count)) { XCTAssertNil($0, "\(count) bytes") }
        }
        for (count, frames) in [(492, 1), (512, 1), (786, 5), (816, 5), (1077, 9), (1184, 9)] {
            try withSession(data.prefix(count)) { session in
                let result = try readAll(try XCTUnwrap(session, "\(count) bytes"))
                XCTAssertNotEqual(result.status, Int(MDDecodeFrame))
                XCTAssertEqual(result.pictures, Array(Self.pictures.prefix(frames)), "\(count) bytes")
            }
        }
    }

    func testForbiddenCodecContainerAndMissingTrackAreRefused() throws {
        try withSession(fixture(Self.forbiddenVP8)) { XCTAssertNil($0) }
        XCTAssertFalse(MDDecoderLastOpenHadNoTrack())
        try withSession(fixture(Self.forbiddenIVF)) { XCTAssertNil($0) }
        try withSession(fixture(Self.losslessVP9), video: false) { XCTAssertNil($0) }
        XCTAssertTrue(MDDecoderLastOpenHadNoTrack())
    }

    #if !os(Windows)
    func testOnlyReadableRegularFilesAreOpened() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fixture(Self.losslessVP9).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try FileHandle(forUpdating: url)
        defer { file.closeFile() }
        var options = MDSessionOptions()
        options.video = true
        XCTAssertNil(MDSessionOpenFile(file.fileDescriptor, &options))
        XCTAssertNil(MDSessionOpenFile(-1, &options))
        try withSession(Data()) { XCTAssertNil($0) }
    }
    #endif

    func testPlaneCopiesCheckTheDestination() throws {
        try withSession(fixture(Self.losslessVP9)) { session in
            let session = try XCTUnwrap(session)
            var bytes = [UInt8](repeating: 7, count: 512)
            XCTAssertFalse(MDSessionCopyPlane(session, 0, &bytes, 16, 256))
            var frame = MDSessionFrame()
            XCTAssertEqual(Int(MDSessionRead(session, &frame)), Int(MDDecodeFrame))
            for (plane, stride, capacity) in [(0, 16, 255), (0, 15, 512), (0, 0, 512), (1, 16, 127), (2, 16, 512), (-1, 16, 512)] {
                XCTAssertFalse(MDSessionCopyPlane(session, Int32(plane), &bytes, stride, capacity))
            }
            XCTAssertEqual(bytes, [UInt8](repeating: 7, count: 512))
            XCTAssertTrue(MDSessionCopyPlane(session, 0, &bytes, 32, 512))
            for row in 0 ..< 16 {
                XCTAssertEqual(Array(bytes[row * 32 ..< row * 32 + 16]), Array(Self.pictures[0].luma[row * 16 ..< row * 16 + 16]))
                XCTAssertEqual(Array(bytes[row * 32 + 16 ..< row * 32 + 32]), [UInt8](repeating: 7, count: 16))
            }
        }
    }

    static func pcm(rate: Int = 44100) -> (Data, Data) {
        func little(_ value: Int, _ bytes: Int) -> Data {
            Data((0 ..< bytes).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
        }
        let samples = Data((0 ..< 40000).map { UInt8(truncatingIfNeeded: $0 * 7 + $0 / 256) })
        var wave = Data("RIFF".utf8) + little(36 + samples.count, 4)
        wave.append(Data("WAVEfmt ".utf8) + little(16, 4))
        wave.append(little(1, 2) + little(2, 2) + little(rate, 4))
        wave.append(little(rate * 4, 4) + little(4, 2) + little(16, 2))
        wave.append(Data("data".utf8) + little(samples.count, 4))
        wave.append(samples)
        return (wave, samples)
    }

    func testResampledPCMDrainsOnceOnTheOutputClock() throws {
        let (wave, samples) = Self.pcm(rate: 22050)
        try checkPCM(wave, count: samples.count / 4 * 2)
        try checkPCM(fixture("T2dnUwACAAAAAAAAAAAAAAAAAAAAABzVxfcBE09wdXNIZWFkAQI4AYC7AAAAAABPZ2dTAAAAAAAAAAAAAAAAAAABAAAASZW+VAEuT3B1c1RhZ3MGAAAAZmZtcGVnAQAAABQAAABlbmNvZGVyPUxhdmMgbGlib3B1c09nZ1MABPgTAAAAAAAAAAAAAAIAAAAu0AWUBgMDAwMDA/z//vz//vz//vz//vz//vz//g=="), count: 4410)
        try checkPCM(fixture("GkXfo59ChoEBQveBAULygQRC84EIQoKEd2VibUKHgQRChYECGFOAZwEAAAAAAAG6EU2bdLpNu4tTq4QVSalmU6yBoU27i1OrhBZUrmtTrIHGTbuMU6uEElTDZ1OsggEwTbuMU6uEHFO7a1OsggGk7AEAAAAAAABZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSalmoCrXsYMPQkBNgIRMYXZmV0GETGF2ZkSJiEBMgAAAAAAAFlSua+WuAQAAAAAAAFzXgQFzxYgAAAAAAAAAAZyBACK1nIN1bmSIgQCGhkFfT1BVU1aqg2MuoFa7hATEtACDgQLhkZ+BArWIQOdwAAAAAABiZIEQY6KTT3B1c0hlYWQBAjgBgLsAAAAAABJUw2fRc3POY8CLY8WIAAAAAAAAAAFnyJlFo4dFTkNPREVSRIeMTGF2YyBsaWJvcHVzZ8ihRaOIRFVSQVRJT05Eh5MwMDowMDowMC4wNTcwMDAwMDAAH0O2dZnngQCglKGMgQAAAP8D//7//v/+daKDNWfgHFO7a5G7j7OBALeK94EB8YIBhvCBAw=="), count: 2205)
    }

    func testPCMAudioKeepsEverySample() throws {
        let (wave, samples) = Self.pcm()
        try checkPCM(wave, count: samples.count / 4, expected: samples)
    }

    private func checkPCM(_ data: Data, count: Int, expected: Data? = nil) throws {
        try withSession(data, video: false) { session in
            let session = try XCTUnwrap(session)
            for replay in [false, true] {
                if replay { XCTAssertTrue(MDSessionSeek(session, 0, 1)) }
                var decoded = Data(), frame = MDSessionFrame()
                while MDSessionRead(session, &frame) == Int32(MDDecodeFrame) {
                    XCTAssertEqual([frame.sampleRate, frame.channels, frame.timescale], [44100, 2, 44100])
                    XCTAssertEqual([frame.pts, frame.duration], [Int64(decoded.count / 4), Int64(frame.sampleCount)])
                    XCTAssertEqual(frame.audioByteCount, frame.sampleCount * 4)
                    var bytes = [UInt8](repeating: 0, count: Int(frame.audioByteCount))
                    XCTAssertFalse(MDSessionCopyAudio(session, &bytes, bytes.count - 1))
                    XCTAssertTrue(MDSessionCopyAudio(session, &bytes, bytes.count))
                    decoded.append(contentsOf: bytes)
                }
                XCTAssertEqual(MDSessionRead(session, &frame), Int32(MDDecodeEnd))
                XCTAssertEqual(decoded.count, count * 4)
                if let expected { XCTAssertEqual(decoded, expected) }
            }
        }
    }

    func testFramePlanesNeedExactGeometry() {
        func valid(width: Int = 15, height: Int = 9, luma: (Int, Int, Int) = (15, 9, 16), chroma: (Int, Int, Int) = (8, 5, 16), chromaOffset: Int = 144, allocation: Int = 224) -> Bool {
            let planes = [MediaDecodePlane(width: luma.0, height: luma.1, bytesPerRow: luma.2, bytesPerElement: 1, offset: 0),
                          MediaDecodePlane(width: chroma.0, height: chroma.1, bytesPerRow: chroma.2, bytesPerElement: 2, offset: chromaOffset)]
            return MediaDecodeLimits.validPlanes(planes, width: width, height: height, alpha: false, bytesPerSample: 1, allocationSize: allocation)
        }
        XCTAssertTrue(valid())
        XCTAssertFalse(valid(width: 17))
        XCTAssertFalse(valid(luma: (15, 8, 16)))
        XCTAssertFalse(valid(chroma: (7, 5, 16)))
        XCTAssertFalse(valid(luma: (15, 9, 14)))
        XCTAssertFalse(valid(chroma: (8, 5, 15)))
        XCTAssertFalse(valid(allocation: 223))
        XCTAssertFalse(valid(chromaOffset: 143))
        XCTAssertFalse(valid(chromaOffset: -1))
        XCTAssertFalse(valid(luma: (15, 9, Int.max)))
        XCTAssertFalse(MediaDecodeLimits.validPlanes([], width: 15, height: 9, alpha: false, bytesPerSample: 1, allocationSize: 224))
        XCTAssertTrue(MediaDecodeLimits.validDimensions(width: 8192, height: 2048))
        XCTAssertFalse(MediaDecodeLimits.validDimensions(width: 8192, height: 2049))
        XCTAssertFalse(MediaDecodeLimits.validDimensions(width: 8193, height: 1))
        XCTAssertFalse(MediaDecodeLimits.validDimensions(width: Int.max, height: Int.max))
    }
}
