#if canImport(AppKit)
import LoomAppKit
#endif
import InputDataUI
import InputTextView
import OnDeviceSpeech
import SwiftSignalKit
import TelegramContext
@testable import ChatCore
@testable import ChatInputPanel
@testable import ChatUI
@testable import MediaRecorder

final class ScriptedRecorder: ChatRecordingState {
    let levels = ValuePipe<Float>(), statuses = ValuePromise<ChatRecordingStatus>(.recording(duration: 1)), trims = ValuePipe<Bool>(), files = Queue()
    var stops = 0
    override var micLevel: Signal<Float, NoError> { levels.signal() }
    override var status: Signal<ChatRecordingStatus, NoError> { statuses.get() }
    override var canPause: Bool { true }
    override var previewData: Signal<ChatRecordingPreviewData?, NoError> { .single(.init(path: "/tmp/no-recording.ogg", duration: 10, waveform: AudioWaveform(samples: Data([8, 0, 4, 0]), peak: 8), thumb: nil)) |> deliverOn(files) }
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
    struct Stage {
        let window: TestWindow, host: ChatInputDocumentHost, panel: ChatInputRecordingPanel, recorder: ScriptedRecorder, context: LoomMediaTestContext
        var level: Double? { panel.overlayScreen?.value(of: "level")?.asDouble }
        func trim(isEnd: Bool, from: Double, to: Double) {
            panel.updateTimeline("drag", ["isEnd": .bool(isEnd), "from": .double(from), "to": .double(to), "ended": true, "w": 300])
        }
        func compose(width: CGFloat) throws {
            let facts: Value = ["w": loomD(width + 24), "h": 52, "kind": "recording", "draft": 0, "minimum": 40, "maximum": 160, "measured": 40, "accessoryH": 0]
            guard case let .record(bar)? = host.drive("compose", [facts, ["duration": 0]])["recording"] else { return XCTFail("the composer placed no recording bar") }
            host.place(motion: .null)
            panel.place(bar, motion: .null)
        }
        func settle() { recorder.files.sync {}; RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        func report(_ status: ChatRecordingStatus) {
            recorder.statuses.set(status)
            settle()
        }
        func press() { window.mouse(.mouseDown, at: window.pointerLocation) }
        static func field(_ key: String, of value: Value?) -> Value? { if case let .record(fields)? = value { fields[key] } else { nil } }

        func point(at offset: CGFloat) throws {
            try compose(width: 480)
            let view = try XCTUnwrap(panel.overlayScreen?.presenter?.view), overlay = try XCTUnwrap(view.hostWindow)
            let disc = view.convert(view.rect(of: try XCTUnwrap(view.element(id: "overlay.disc"))), to: nil)
            let center = window.point(CGPoint(x: disc.midX, y: disc.midY), from: overlay)
            #if canImport(AppKit)
            let mouse = NSEvent.mouseLocation, target = window.convertPoint(toScreen: center)
            window.setFrameOrigin(CGPoint(x: window.frame.minX + mouse.x - target.x + offset, y: window.frame.minY + mouse.y - target.y))
            (window as? PointerWindow)?.pointer = window.convertPoint(fromScreen: mouse)
            #else
            window.mouse(.mouseMoved, at: CGPoint(x: center.x - offset, y: center.y))
            #endif
            try compose(width: 480)
        }

        func release() {
            window.mouse(.mouseUp, at: window.pointerLocation)
            settle()
        }
    }

    func recording(_ run: (Stage, () -> (sent: Int, cleared: Int)) throws -> Void) throws {
        let context = try makeLoomContext()
        var counts = (sent: 0, cleared: 0)
        MediaRecorderHooks.setPendingRecording = { _, _, _, _ in counts.sent += 1 }
        MediaRecorderHooks.clearRecordingState = { _ in counts.cleared += 1 }
        let window = UITestBootstrap.pointerWindow(size: CGSize(width: 504, height: 300))
        context.playbackWindow = window
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history), recorder = ScriptedRecorder(autohold: false)
        let panel = ChatInputRecordingPanel(chatInteraction: interaction, recorder: recorder), content = try XCTUnwrap(window.contentView)
        let host = try ChatInputDocumentHost.inScene(LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, size: content.bounds.size, frame: NSRect(x: 0, y: 248, width: 504, height: 52))
        content.addSubview(host.view)
        panel.screen.attach(to: host, role: "recording")
        panel.setWindow(window)
        let stage = Stage(window: window, host: host, panel: panel, recorder: recorder, context: context)
        try stage.compose(width: 480)
        defer { panel.setWindow(nil); window.close() }
        stage.settle()
        try run(stage) { counts }
    }

    func testATrimmedRangeSurvivesAResizeAndIsSentOnce() throws {
        for accepted in [true, false] {
            try recording { stage, counts in
                try stage.point(at: 0)
                stage.panel.dragged(dx: 0, dy: 120)
                stage.report(.paused(duration: 10))
                XCTAssertEqual(stage.panel.trimRange, 0 ..< 10)
                stage.trim(isEnd: false, from: 2, to: 10)
                stage.trim(isEnd: true, from: 2, to: 7)
                XCTAssertEqual(stage.recorder.trimRange, 2 ..< 7)
                try stage.compose(width: 360)
                XCTAssertEqual(stage.panel.trimRange, 2 ..< 7)
                for _ in 0..<2 { stage.recorder.send(from: stage.panel, via: .release) }
                XCTAssertEqual(counts().sent, 0, "the audio is still being cut")
                if !accepted { stage.recorder.discard(from: stage.panel) }
                for _ in 0..<2 { stage.recorder.trims.putNext(true) }
                stage.settle()
                XCTAssertEqual(counts().sent, accepted ? 1 : 0)
            }
        }
    }

    func testALockedAppPausesTheRecordingAndTakesItsControlsUntilTheUnlock() throws {
        try recording { stage, counts in
            func lock(_ locked: Bool) {
                stage.context.lockState.isPasscodeLocked = locked
                stage.settle()
            }
            try stage.point(at: 0)
            lock(true)
            XCTAssertNil(stage.panel.overlayScreen)
            stage.release()
            stage.panel.setWindow(stage.window)
            XCTAssertNil(stage.panel.overlayScreen, "the composer doesn't bring the controls back")
            XCTAssertEqual(counts().sent, 0)
            lock(false)
            XCTAssertNotNil(stage.panel.overlayScreen)
            XCTAssertTrue(stage.panel.isPaused)
            XCTAssertEqual(counts().cleared, 0, "the recording is kept")
        }
    }

    private func recordingNotice(sent: Int, _ run: (Stage) throws -> Void) throws -> String {
        let provider = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = provider }
        var texts: [String] = []
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, _ in
            if case let .record(prompt) = spec { texts.append(prompt["text"]?.asString ?? "") }
        }
        try recording { stage, counts in
            let windows = [stage.window, UITestBootstrap.window(size: stage.window.frame.size)]
            defer { windows.forEach { LoomModals.closeAll(in: $0) }; windows[1].close() }
            windows.forEach { XCTAssertTrue(LoomScreens.present(LoomScreenModal(UITestBootstrap.page()), for: $0, style: .overlay.animated(false))) }
            try run(stage)
            XCTAssertEqual([counts().sent, counts().cleared], [sent, 1])
            XCTAssertEqual(windows.map { LoomModals.has(in: $0) }, [false, true])
        }
        return try XCTUnwrap(texts.count == 1 ? texts.first : nil, "\(texts)")
    }

    func testWithoutAMicrophoneTheRecorderClosesAndSaysWhy() throws {
        let text = try recordingNotice(sent: 0) { stage in
            stage.report(.interrupted(.microphone, duration: 0))
            XCTAssertTrue(stage.recorder.isCancelled)
        }
        XCTAssertTrue(text.contains("microphone") || text == "Chat.Input.Dictation.Error.NoInput", text)
    }

    func testAMicrophoneThatGoesAwayPausesAndKeepsTheRecordingUntilItIsSent() throws {
        _ = try recordingNotice(sent: 1) { stage in
            try stage.point(at: 160)
            stage.report(.interrupted(.microphone, duration: 10))
            XCTAssertTrue(stage.panel.isPaused)
            try stage.release()
            XCTAssertFalse(stage.recorder.isCancelled, "letting go of the button doesn't throw away what was said")
            XCTAssertEqual(stage.panel.trimRange, 0 ..< 10)
            stage.recorder.send(from: stage.panel.chatInteraction, via: .release)
        }
    }

    func testALockedRoundVideoIsSentByItsButtonUnlessAWindowCoversIt() throws {
        let usual = VideoRecorderModal.open
        defer { VideoRecorderModal.open = usual }
        try recording { stage, counts in
            func show() -> LoomScreenModal {
                let modal = LoomScreenModal(UITestBootstrap.page())
                XCTAssertTrue(LoomScreens.present(modal, for: stage.window, style: .overlay.animated(false)))
                return modal
            }
            defer { LoomModals.closeAll(in: stage.window) }
            VideoRecorderModal.open = { _, _, _ in show() }
            _ = VideoRecorderModal.present(stage.context, ChatRecordingVideoState(context: stage.context, liveUpload: false, autohold: false), { _, _ in }, {})
            stage.panel.dragged(dx: 0, dy: 120)
            try stage.point(at: 0)
            let cover = show()
            stage.press()
            XCTAssertEqual(counts().sent, 0, "the window over the recorder takes the press")
            cover.close()
            stage.settle()
            stage.press()
            XCTAssertEqual(counts().sent, 1)
        }
    }

    func testTheClockRunsInTheDocumentAndFollowsTheRecorderAfterAJump() throws {
        try recording { stage, _ in
            func drawn(_ key: String) -> Value? { Stage.field(key, of: stage.host.view.runtime.value(of: "recorder")) }
            func clock(_ key: String) -> Double? { Stage.field(key, of: drawn("clock"))?.asDouble }
            let started = try XCTUnwrap(clock("at"))
            XCTAssertEqual(clock("duration"), 1)
            stage.report(.recording(duration: 1.04 + PlatformClock.now - started))
            XCTAssertEqual(clock("at"), started, "a small difference doesn't restart the clock")
            stage.report(.recording(duration: 65))
            XCTAssertEqual(clock("duration"), 65)
            stage.report(.paused(duration: 10))
            XCTAssertEqual(clock("duration"), 10)
            XCTAssertEqual(drawn("wave"), [1.0, 0.5], "the paused bar shows what was said")
        }
    }

    func testClosingTheRecorderEndsPlaybackAndIgnoresALatePosition() throws {
        try recording { stage, _ in
            stage.panel.dragged(dx: 0, dy: 120)
            stage.report(.paused(duration: 10))
            try XCTUnwrap(stage.panel.previewPlayer).seek(to: 4)
            XCTAssertEqual(stage.panel.timeline["position"]?.asDouble, 4)
            stage.panel.animateOut {}
            XCTAssertNil(stage.panel.previewPlayer)
            stage.trim(isEnd: true, from: 0, to: 5)
            XCTAssertEqual(stage.recorder.trimRange, 0 ..< 10, "a dismissed recorder keeps its range")
        }
    }

    func testALateRecognizerCallbackDoesNothingAfterDictationIsDismissed() throws {
        let context = try makeLoomContext()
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
        let window = UITestBootstrap.window(), provider = LoomAsk.presentProvider
        (context.playbackWindow, LoomAsk.presentProvider) = (window, nil)
        defer { LoomAsk.presentProvider = provider; window.close() }
        for (token, end) in [(1, { dictation.perform(.cancel) }), (2, { engine.onFinish?(.failed) })] as [(Int, () -> Void)] {
            let typed = ChatTextInputState(inputText: "typed \(token)")
            dictation.prepareComposer()
            dictation.begin(with: engine, token: token)
            dictation.composerDidUpdate(typed)
            interaction.updateEffectiveInputState(typed)
            end()
            XCTAssertEqual(interaction.presentation.effectiveInput.inputText, typed.inputText, "what was typed during the dictation stays")
        }
    }

    func testChipsFollowTheFieldAndTheDictationGlowIsDrawnWhileListeningAndIgnoresALateLevel() throws {
        let context = try makeLoomContext()
        let window = UITestBootstrap.window(size: CGSize(width: 600, height: 420)); defer { window.close() }
        context.playbackWindow = window
        let chat = ChatControllerView(frame: NSRect(x: 0, y: 0, width: 600, height: 420), chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history))
        window.show(chat.view)
        chat.updateLayout()
        let field = chat.inputView.textFieldContainer
        chat.setActionChips([.init(id: "sum", title: "Summarize", icon: "", style: .suggested, tap: { _ in })])
        let chips = try XCTUnwrap(chat.view.element(id: try XCTUnwrap(chat.actionChipsLoom).screen.prefix + "chips.root"))
        XCTAssertEqual(chat.view.rect(of: chips), NSRect(x: field.frame.minX, y: field.frame.minY - 40, width: field.frame.width, height: 34))
        chat.setActionChips([])
        XCTAssertNil(chat.actionChipsLoom)
        let glow = try XCTUnwrap(chat.showTranscriptionAura(context: context))
        func drawn(_ key: String) -> Value? { Stage.field(key, of: glow.screen.value(of: "a")) }
        glow.setListening(true, animated: true)
        XCTAssertEqual([drawn("w")?.asDouble, drawn("o")?.asDouble], [Double(field.frame.width) + 60.0, 1])
        XCTAssertFalse(drawn("fpaths")?.asList?.first?.asString?.isEmpty ?? true)
        glow.setListening(false, animated: true)
        XCTAssertEqual(drawn("o")?.asDouble, 0)
        glow.updateLevel(1)
        XCTAssertEqual(drawn("level")?.asDouble, 0)
    }

    func testFormattedTextPastedOverAWordChangesTheInputOnce() throws {
        try cardContext { _, _, chat in
            chat.update { $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: "one two three", selectionRange: 4 ..< 7, attributes: [])) }
            var inputs = [ChatTextInputState]()
            let updates = chat.effectiveInputUpdates.start(next: { inputs.append($0.value) })
            defer { updates.dispose() }
            ChatDocumentPasteCoordinator().paste(.single(RichTextPaste(runs: [.init(text: "bold", isBold: true)])), interaction: chat) { $1($0.state) }
            XCTAssertEqual(inputs.dropFirst(), [ChatTextInputState(inputText: "one bold three", selectionRange: 8 ..< 8, attributes: [.bold(4 ..< 8)])])
        }
    }
}
