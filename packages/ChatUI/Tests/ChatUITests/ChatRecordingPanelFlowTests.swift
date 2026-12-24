import AppKit
import InputDataUI
import InputTextView
import LoomAppKit
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import XCTest
@testable import ChatCore
@testable import ChatInputPanel
@testable import ChatUI
@testable import MediaRecorder

private final class ScriptedRecorder: ChatRecordingState {
    let levels = ValuePipe<Float>(), statuses = ValuePromise<ChatRecordingStatus>(.recording(duration: 1)), trims = ValuePipe<Bool>()
    var stops = 0
    override var micLevel: Signal<Float, NoError> { levels.signal() }
    override var status: Signal<ChatRecordingStatus, NoError> { statuses.get() }
    override var canPause: Bool { true }
    override var previewData: Signal<ChatRecordingPreviewData?, NoError> { .single(.init(path: "/tmp/no-recording.ogg", duration: 10, waveform: nil, thumb: nil)) }
    override func pause() { statuses.set(.paused(duration: 10)) }
    override func resume() { statuses.set(.recording(duration: 10)) }
    override func stop() { stops += 1 }
    override func performTrim(_ range: Range<Double>) -> Signal<Bool, NoError> { trims.signal() }
}

private final class ScriptedDictation: ChatDictationEngine, ChatVoiceTranscriptionPanelHost {
    var onTranscript: ((String) -> Void)?, onLevel: ((CGFloat) -> Void)?, onFinish: ((ChatDictationError?) -> Void)?
    var levels = 0, cancels = 0
    func start() {}
    func stop() {}
    func cancel() { cancels += 1 }
    var transcriptionEditor: InputEditingSession? { nil }
    func updateTranscriptionLevel(_ level: CGFloat) { levels += 1 }
    func animateTranscriptionButton(from origin: ChatDictationButtonOrigin) {}
    func hideTranscriptionView(animated: Bool) {}
    func showDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom) -> Bool { false }
    func hideDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom, animated: Bool) {}
    func showTranscriptionAura(context: any AccountContextProtocol) -> ChatVoiceTranscriptionLoom? { nil }
}

extension ChatHistoryMediaModeTests {
    private struct Stage {
        let window: Window, host: ChatInputDocumentHost, panel: ChatInputRecordingPanel, recorder: ScriptedRecorder
        var level: Double? { panel.overlayScreen?.value(of: "level")?.asDouble }
        func trim(isEnd: Bool, from: Double, to: Double) {
            panel.updateTimeline("drag", ["isEnd": .bool(isEnd), "from": .double(from), "to": .double(to), "ended": true, "w": 300])
        }
        func compose(width: CGFloat) throws {
            let facts: Value = ["w": loomD(width + 24), "h": 52, "kind": "recording", "draft": 0, "minimum": 40, "maximum": 160, "measured": 40, "accessoryH": 0]
            guard case let .record(bar)? = host.drive("compose", [facts, ["duration": 0]])["recording"] else { return XCTFail("the composer placed no recording bar") }
            host.place(transition: .immediate)
            panel.place(bar, transition: .immediate)
        }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

        func point(at offset: CGFloat) throws {
            try compose(width: 480)
            let view = try XCTUnwrap(panel.overlayScreen?.presenter?.view), overlay = try XCTUnwrap(view.window)
            let disc = overlay.convertToScreen(view.convert(view.rect(of: try XCTUnwrap(view.element(id: "overlay.disc"))), to: nil)), mouse = NSEvent.mouseLocation
            window.setFrameOrigin(NSPoint(x: window.frame.minX + mouse.x - disc.midX + offset, y: window.frame.minY + mouse.y - disc.midY))
            try compose(width: 480)
        }

        func release() throws {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: window.mouseLocationOutsideOfEventStream, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)))
            settle()
        }
    }

    private func recording(_ run: (Stage, () -> (sent: Int, cleared: Int)) throws -> Void) throws {
        UITestBootstrap.install()
        let shared = try sharedCardAccount(), context = LoomMediaTestContext(account: shared.account, accountManager: shared.accountManager)
        var counts = (sent: 0, cleared: 0)
        MediaRecorderHooks.install(.init(setPendingRecording: { _, _, _, _ in counts.sent += 1 }, clearRecordingState: { _ in counts.cleared += 1 }))
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 504, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        context.playbackWindow = window
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history), recorder = ScriptedRecorder(autohold: false)
        let panel = ChatInputRecordingPanel(chatInteraction: interaction, recorder: recorder), content = try XCTUnwrap(window.contentView)
        let host = try ChatInputDocumentHost.inScene(LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, size: content.bounds.size, frame: NSRect(x: 0, y: 248, width: 504, height: 52))
        content.addSubview(host.view)
        panel.screen.attach(to: host, role: "recording")
        panel.setWindow(window)
        let stage = Stage(window: window, host: host, panel: panel, recorder: recorder)
        try stage.compose(width: 480)
        defer { panel.setWindow(nil); window.close() }
        stage.settle()
        try run(stage) { counts }
    }

    func testAShortPressSendsOnceAndTheClosedRecorderHearsNothing() throws {
        try recording { stage, counts in
            try stage.point(at: 0)
            stage.recorder.levels.putNext(0)
            stage.settle()
            XCTAssertEqual(stage.level, 0)
            stage.recorder.levels.putNext(2)
            stage.settle()
            XCTAssertEqual(stage.level, 2)
            for _ in 0 ..< 2 {
                try stage.point(at: 0)
                try stage.release()
            }
            XCTAssertEqual(counts().sent, 1)
            XCTAssertEqual(stage.recorder.stops, 1)
            stage.panel.animateOut {}
            stage.recorder.levels.putNext(4)
            stage.settle()
            XCTAssertEqual(stage.level, 2, "no microphone level reaches a dismissed recorder")
            try stage.release()
            XCTAssertEqual(counts().sent, 1)
        }
    }

    func testReleasingAwayFromTheButtonDiscardsUntilTheRecordingIsLocked() throws {
        try recording { stage, counts in
            try stage.point(at: 160)
            try stage.release()
            XCTAssertTrue(stage.recorder.isCancelled)
            XCTAssertEqual(counts().sent, 0)
            XCTAssertEqual(counts().cleared, 1)
        }
        try recording { stage, counts in
            try stage.point(at: 160)
            stage.panel.dragged(dx: 0, dy: 60)
            XCTAssertFalse(stage.recorder.isCancelled)
            stage.panel.dragged(dx: 0, dy: 120)
            stage.settle()
            try stage.release()
            XCTAssertFalse(stage.recorder.isCancelled, "a locked recording survives the release")
            XCTAssertEqual(counts().sent, 0)
        }
    }

    func testATrimmedRangeSurvivesAResizeAndIsSentOnce() throws {
        for accepted in [true, false] {
            try recording { stage, counts in
                try stage.point(at: 0)
                stage.panel.dragged(dx: 0, dy: 120)
                stage.recorder.pause()
                stage.settle()
                XCTAssertEqual(stage.panel.trimRange, 0 ..< 10)
                stage.trim(isEnd: false, from: 2, to: 10)
                stage.trim(isEnd: true, from: 2, to: 7)
                XCTAssertEqual(stage.recorder.trimRange, 2 ..< 7)
                try stage.compose(width: 360)
                XCTAssertEqual(stage.panel.trimRange, 2 ..< 7)
                stage.recorder.send(from: stage.panel, via: .release)
                stage.recorder.send(from: stage.panel, via: .release)
                XCTAssertEqual(counts().sent, 0, "the audio is still being cut")
                if !accepted { stage.recorder.discard(from: stage.panel) }
                stage.recorder.trims.putNext(true)
                stage.recorder.trims.putNext(true)
                stage.settle()
                XCTAssertEqual(counts().sent, accepted ? 1 : 0)
            }
        }
    }

    func testTheClockRunsInTheDocumentAndFollowsTheRecorderAfterAJump() throws {
        try recording { stage, _ in
            func clock(_ key: String) -> Double? {
                guard case let .record(recorder)? = stage.host.view.runtime.value(of: "recorder"), case let .record(clock)? = recorder["clock"] else { return nil }
                return clock[key]?.asDouble
            }
            let started = try XCTUnwrap(clock("at"))
            XCTAssertEqual(clock("duration"), 1)
            stage.recorder.statuses.set(.recording(duration: 1.04 + PlatformClock.now - started))
            stage.settle()
            XCTAssertEqual(clock("at"), started, "a small difference doesn't restart the clock")
            stage.recorder.statuses.set(.recording(duration: 65))
            stage.settle()
            XCTAssertEqual(clock("duration"), 65)
            stage.recorder.pause()
            stage.settle()
            XCTAssertEqual(clock("duration"), 10)
        }
    }

    func testClosingTheRecorderEndsPlaybackAndIgnoresALatePosition() throws {
        try recording { stage, _ in
            stage.panel.dragged(dx: 0, dy: 120)
            stage.recorder.pause()
            stage.settle()
            let player = try XCTUnwrap(stage.panel.previewPlayer)
            player.seek(to: 4)
            XCTAssertEqual(stage.panel.timeline["position"]?.asDouble, 4)
            stage.panel.animateOut {}
            XCTAssertNil(stage.panel.previewPlayer)
            stage.trim(isEnd: true, from: 0, to: 5)
            XCTAssertEqual(stage.recorder.trimRange, 0 ..< 10, "a dismissed recorder keeps its range")
        }
    }

    func testALateRecognizerCallbackDoesNothingAfterDictationIsDismissed() throws {
        UITestBootstrap.install()
        let shared = try sharedCardAccount(), context = LoomMediaTestContext(account: shared.account, accountManager: shared.accountManager)
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history), engine = ScriptedDictation()
        let dictation = ChatVoiceTranscription(chatInteraction: interaction, panelHost: engine)
        dictation.prepareComposer()
        dictation.begin(with: engine, token: 0)
        engine.onLevel?(0.5)
        engine.onTranscript?("hello")
        XCTAssertEqual(interaction.presentation.effectiveInput.inputText, "hello")
        dictation.dismiss(animated: false)
        XCTAssertEqual(engine.cancels, 1)
        engine.onTranscript?("too late")
        engine.onLevel?(1)
        engine.onFinish?(.unavailable)
        XCTAssertEqual(interaction.presentation.effectiveInput.inputText, "hello")
        XCTAssertEqual(engine.levels, 1)
        XCTAssertFalse(dictation.isActive)
    }

    func testRevealedLettersHideBehindSymbolsAndThenShowTheText() throws {
        UITestBootstrap.install()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let editor = InputEditingSession(size: NSSize(width: 300, height: 80)), content = try XCTUnwrap(window.contentView)
        content.wantsLayer = true
        editor.scrollView.frame = content.bounds
        content.addSubview(editor.scrollView)
        let text = editor.inputView as! MacTextEditor, effect = ChatDictationTextEffect(editor: editor, animationsEnabled: true)
        try XCTSkipUnless(effect.canAnimate)
        text.insertText("ab", replacementRange: NSRange(location: 0, length: 0))
        func alpha(_ index: Int) -> CGFloat? { (text.textLayout.manager.temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor)?.alphaComponent }
        func symbols(_ layer: CALayer?) -> Int { (layer?.name == "dictationScramble" ? 1 : 0) + (layer?.sublayers ?? []).reduce(0) { $0 + symbols($1) } }
        effect.revealChange(from: "", to: "ab")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        effect.redraw()
        XCTAssertEqual(alpha(0), 0)
        XCTAssertEqual(alpha(1), 0)
        XCTAssertEqual(symbols(content.layer), 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        effect.redraw()
        XCTAssertNil(alpha(0))
        XCTAssertNil(alpha(1))
        XCTAssertEqual(symbols(content.layer), 0)
    }

    func testChipsFollowTheFieldAndTheDictationGlowIsDrawnWhileListeningAndIgnoresALateLevel() throws {
        UITestBootstrap.install()
        let shared = try sharedCardAccount(), context = LoomMediaTestContext(account: shared.account, accountManager: shared.accountManager)
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 600, height: 420), styleMask: .borderless, backing: .buffered, defer: true)
        context.playbackWindow = window
        let chat = ChatControllerView(frame: NSRect(x: 0, y: 0, width: 600, height: 420), chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history))
        window.contentView = chat.view
        chat.updateLayout(transition: .immediate)
        let field = chat.inputView.textFieldContainer
        chat.setActionChips([.init(id: "sum", title: "Summarize", icon: "", style: .suggested, tap: { _ in })])
        let chips = try XCTUnwrap(chat.view.element(id: try XCTUnwrap(chat.actionChipsLoom).screen.prefix + "chips.root"))
        XCTAssertEqual(chat.view.rect(of: chips), NSRect(x: field.frame.minX, y: field.frame.minY - 40, width: field.frame.width, height: 34))
        chat.setActionChips([])
        XCTAssertNil(chat.actionChipsLoom)
        let glow = try XCTUnwrap(chat.showTranscriptionAura(context: context))
        func drawn(_ key: String) -> Value? {
            guard case let .record(aura)? = glow.screen.value(of: "a") else { return nil }
            return aura[key]
        }
        glow.setListening(true, animated: true)
        XCTAssertEqual(drawn("w")?.asDouble, field.frame.width + 60)
        XCTAssertEqual(drawn("o")?.asDouble, 1)
        XCTAssertFalse(drawn("fpaths")?.asList?.first?.asString?.isEmpty ?? true)
        glow.setListening(false, animated: true)
        XCTAssertEqual(drawn("o")?.asDouble, 0)
        glow.updateLevel(1)
        XCTAssertEqual(drawn("level")?.asDouble, 0)
    }
}
