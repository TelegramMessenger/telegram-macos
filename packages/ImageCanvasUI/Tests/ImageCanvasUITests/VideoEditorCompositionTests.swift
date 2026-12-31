import AppAnalytics
import PlatformServices
import PlatformTestSupport
import SwiftSignalKit
import TelegramMediaImages
import XCTest
@testable import ImageCanvasUI

final class VideoEditorCompositionTests: XCTestCase {
    func testPreviewTakesTheCompositionPlayerNotTheOneForFiles() {
        let previous = Platform.current, films = StandInFilms(), url = URL(fileURLWithPath: "/film.mp4")
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(films: films))
        let cut = spec("film.mp4", enhance: 0)
        XCTAssertEqual(EditVideoExport.outputDimensions(cut, display: CGSize(width: 4096, height: 2304)), CGSize(width: 3840, height: 2160))
        XCTAssertEqual(EditVideoExport.outputDimensions(cut, display: CGSize(width: 2304, height: 4096)), CGSize(width: 2160, height: 3840))
        EditVideoEditorSession(context: nil, url: url, edited: nil, info: Platform.current.mediaEditing?.inspect(url: url, forTrimming: true), onCancelled: nil, completion: { _, _ in }).detach()
        XCTAssertEqual(films.composed.fills, false, "the preview went to the player that knows only files")
    }

    private func spec(_ name: String, enhance: Int) -> EditVideoRenderSpec {
        EditVideoRenderSpec(url: URL(fileURLWithPath: "/" + name), trimStart: 0, trimEnd: 1, isMuted: true, tools: [.enhance: enhance])
    }

    private func rendered(_ name: String, enhance: Int, isCancelled: @escaping () -> Bool = { false }) -> PlatformVideoComposition? {
        let spec = spec(name, enhance: enhance)
        return EditVideoRenderer.videoComposition(for: .url(spec.url), spec: spec, renderSize: CGSize(width: 32, height: 16), isCancelled: isCancelled)
    }

    func testAnEnhancedVideoWaitsForItsStillAndIsNotWrittenWithoutIt() throws {
        let previous = Platform.current, films = StandInFilms(), helpers = HeadlessIsolatedHelpers(), opened = Locked<[String]>([]), made = Locked<PlatformVideoComposition?>(nil)
        let stopped = ["0": DispatchSemaphore(value: 0), "100": DispatchSemaphore(value: 0)], isWaiting = DispatchSemaphore(value: 0), isMade = DispatchSemaphore(value: 0)
        films.film = { url in
            stopped[url.lastPathComponent]?.signal()
            return StandInPictures.contents(3840, 2160, exportBytes: 300 << 20)
        }
        films.onOpen = { url in
            opened.add(url.lastPathComponent)
            return url.lastPathComponent == "missing" ? nil : StandInPictures { _, column in UInt8(60 + column * 4) }
        }
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(isolatedHelpers: helpers, films: films))
        let running = try XCTUnwrap(films.mediaEditing.makeSampleReader(for: try XCTUnwrap(rendered("running", enhance: 0)), audioChannels: 2))
        XCTAssertTrue(running.start())
        XCTAssertEqual(opened.value, [])
        XCTAssertNotNil(running.nextSample(.video))
        XCTAssertFalse(running.failed)
        for (name, isAsked) in stopped {
            let export = EditVideoExport.export(spec(name, enhance: Int(name) ?? 0), render: true, growth: { _, _, _ in }).start(next: { XCTAssertNil($0) })
            XCTAssertEqual(isAsked.wait(timeout: .now() + 10), .success)
            export.dispose()
        }
        DispatchQueue.global().async {
            made.value = self.rendered("film", enhance: 100) {
                isWaiting.signal()
                return false
            }
            isMade.signal()
        }
        XCTAssertEqual(isWaiting.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(opened.value, ["running"])
        running.cancel()
        XCTAssertEqual(isMade.wait(timeout: .now() + 10), .success)
        let pictures = try [try XCTUnwrap(made.value), try XCTUnwrap(rendered("film", enhance: 0))].map { composition in
            try XCTUnwrap(films.mediaEditing.frame(of: .composition(composition), at: 0, maximumSize: .zero, tolerance: 0)?.pixels).premultipliedRGBA
        }
        XCTAssertNotEqual(pictures[0], pictures[1])
        made.value = nil
        XCTAssertNil(rendered("missing", enhance: 100))
        let isRefused = expectation(description: "a film that can't be opened")
        _ = EditVideoExport.export(spec("missing", enhance: 0), render: true, growth: { _, _, _ in }).start(next: { XCTAssertNil($0) }, completed: { isRefused.fulfill() })
        wait(for: [isRefused], timeout: 10)
        XCTAssertTrue(opened.value.allSatisfy { stopped[$0] == nil })
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.mediaDecode.name), 0)
    }

    func testFailingToReadSoundDoesNotMakeThePendingVideoAnAnimation() throws {
        let previous = Platform.current, url = URL(fileURLWithPath: "/sound.mp4")
        defer { Platform.install(previous) }
        let film = try XCTUnwrap(StandInPictures.contents())
        let unreadable = PlatformMediaContents(duration: film.duration, picture: film.picture, unreadableSounds: [.init(start: 0, end: film.duration.seconds)])
        for (contents, muted, hasAudio) in [(unreadable, false, true), (unreadable, true, false), (film, false, false), (nil, false, true)] as [(PlatformMediaContents?, Bool, Bool)] {
            let films = StandInFilms(), closing = Locked(false), paths = Locked<[String]>([])
            Platform.install(Platform.headless(films: films))
            films.film = { _ in
                if closing.value && Thread.isMainThread { XCTFail("finishing the edit must not reopen the movie on the main thread") }
                return contents
            }
            let edit = EditedVideoData(originalUrl: url, trimStart: 0, trimEnd: 1, isMuted: muted, quality: .high)
            let session = EditVideoEditorSession(context: nil, url: url, edited: edit, info: Platform.current.mediaEditing?.inspect(url: url, forTrimming: true), onCancelled: nil) { new, _ in paths.add(new.path) }
            closing.value = true
            session.finish()
            session.close()
            XCTAssertEqual(paths.value.count, 1)
            let path = try XCTUnwrap(paths.value.first)
            defer { PendingVideoRenders.shared.cancel(path: path) }
            XCTAssertEqual(PendingVideoRenders.shared.info(for: path)?.hasAudio, hasAudio)
        }
    }

    func testAnEditedVideoIsExportedAfterItsStillAndTheEditorGivesItsFilmBack() throws {
        let previous = Platform.current, films = StandInFilms(), url = URL(fileURLWithPath: "/film.mp4")
        let opened = DispatchSemaphore(value: 0), room = DispatchSemaphore(value: 0)
        films.film = { _ in StandInPictures.contents() }
        films.pictureEncoder = { _ in EditVideoExportFilesTests.Encoder() }
        films.onOpen = { _ in
            opened.signal()
            room.wait()
            return nil
        }
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(films: films))
        var path = ""
        let session = EditVideoEditorSession(context: nil, url: url, edited: EditedVideoData(originalUrl: url, trimStart: 0, trimEnd: 1), info: Platform.current.mediaEditing?.inspect(url: url, forTrimming: true), onCancelled: nil) { new, _ in path = new.path }
        XCTAssertEqual(opened.wait(timeout: .now() + 10), .success)
        room.signal()
        session.finish()
        let info = try XCTUnwrap(PendingVideoRenders.shared.info(for: path))
        XCTAssertEqual(opened.wait(timeout: .now() + 10), .success)
        room.signal()
        XCTAssertEqual(opened.wait(timeout: .now() + 10), .success)
        let isMade = expectation(description: "the export begins when the still is made")
        DispatchQueue.global().async {
            if info.frame == nil { isMade.fulfill() }
        }
        wait(for: [isMade], timeout: 10)
        room.signal()
        PendingVideoRenders.shared.cancel(path: path)
        let clears = films.composed.clears
        session.close()
        XCTAssertGreaterThan(films.composed.clears, clears)
    }

    func testTheEditorReadsItsFilmAwayFromTheMainThreadBeforeItOpens() {
        let previous = Platform.current, films = StandInFilms(), original = URL(fileURLWithPath: "/original.mp4"), asked = DispatchSemaphore(value: 0), answer = DispatchSemaphore(value: 0)
        films.film = { url in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(url, original)
            asked.signal()
            _ = answer.wait(timeout: .now() + 10)
            return StandInPictures.contents()
        }
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(films: films))
        let opened = expectation(description: "the editor opens once its film is read")
        var isGiven = false
        let edit = EditedVideoData(originalUrl: original, trimStart: 0, trimEnd: 1)
        let opening = makeVideoEditor(context: nil, url: URL(fileURLWithPath: "/cut.mp4"), edited: edit, analytics: Analytics.shared.unresolvedContext(), onCancelled: {}, completion: { _, _ in }).start(next: { _ in isGiven = true }, completed: { opened.fulfill() })
        defer { opening.dispose() }
        XCTAssertEqual(asked.wait(timeout: .now() + 10), .success)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { answer.signal() }
        wait(for: [opened], timeout: 10)
        XCTAssertTrue(isGiven, "a film that takes long to read must not lose its editor")
    }
}
