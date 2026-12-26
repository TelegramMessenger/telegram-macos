import TelegramContext
import PlatformServices
import Foundation
import AppAnalytics
import LoomSignalBridge
import FoundationUtils; import Colors
import SwiftSignalKit
import InputDataUI
import LoomCore
import LoomUI
import MediaRecorder
import TelegramTheme


typealias RecorderWindow = HandlerWindow & DesktopWindow

final class StoryRecorderOverlayWindowController {
    private let overlay: LoomEmbeddedScreen?
    private var previousTime = Date()
    private let window: RecorderWindow
    private let parent: RecorderWindow
    private let micDisposable = MetaDisposable()
    private var startMouseLocation: NSPoint = .zero
    private let lockWindow: RecorderWindow
    private let arguments: StoryArguments
    private let lock: LoomEmbeddedScreen?
    private weak var bar: StoryInputBar?
    private let hud: LoomEmbeddedScreen?
    private static var serial = 0
    let key: String
    private(set) lazy var hudControl = hud.map { hud in
        LoomHostedControl(hud.view, motion: true) { [weak self] element in self?.resize(element.frame.size) }
    }
    private var hudSize: CGSize
    private var onLeft: (() -> Void)?
    private let statusDisposable = MetaDisposable()
    private var visible = false
    private(set) var removing = false

    init?(bar: StoryInputBar, recorder: ChatRecordingState, state: StoryInteraction.State, arguments: StoryArguments, parent: RecorderWindow, animated: Bool) {
        self.bar = bar
        Self.serial += 1
        key = "storyInput:recording:\(Self.serial)"
        hudSize = (bar.activeRect ?? bar.bounds).size
        let icons = darkAppearance.icons
        let colors = darkAppearance.colors
        let assets = ["storyRecording:voice": icons[.chatOverlayVoiceRecording], "storyRecording:video": icons[.chatOverlayVideoRecording],
                      "storyRecording:fixed": icons[.chatOverlaySendRecording], "storyRecording:arrow": icons[.chatOverlayLockArrowRecording]]
        let images = LoomClosureImageSource(prefix: "storyRecording:") { assets[$0] }
        let sizes = Dictionary(uniqueKeysWithValues: assets.map { key, image in
            (key, Value.record(["name": .string(key), "w": .double(image.backingSize.width), "h": .double(image.backingSize.height)]))
        })
        let palette: Value = .record([
            "accent": .string(colors.accent.storyInputHex), "text": .string(colors.text.storyInputHex), "red": .string(colors.redUI.storyInputHex),
            "background": .string(colors.background.storyInputHex), "ink": .string(colors.accentIcon.storyInputHex),
            "voiceWidth": .double(icons[.chatVoiceRecording].backingSize.width), "videoWidth": .double(icons[.chatVideoRecording].backingSize.width)
        ])
        func screen(_ frame: NSRect) -> LoomEmbeddedScreen? {
            guard let environment = InputDataUIHooks.loomEnvironment(darkAppearance) else { return nil }
            return LoomEmbeddedScreen(.bundled(id: "stories.viewer.recording", bundle: .module), environment: environment, account: nil,
                                      frame: frame, state: ["recordingIcons": .record(sizes), "recordingColors": palette,
                                          "recordingAudio": .bool((recorder is ChatRecordingAudioState)), "recordingVoice": .bool(state.recordType == .voice),
                                          "recordingAnimated": .bool(animated)], images: images)
        }
        hud = screen(hudSize.bounds)
        self.parent = parent
        self.arguments = arguments
        let size = NSMakeSize(120, 120)

        overlay = screen(size.bounds)
        overlay?.view.layer?.masksToBounds = true
        overlay?.view.layer?.cornerRadius = size.width / 2

        let lockFrame = NSMakeRect(0, 0, 26, 50)
        lock = screen(lockFrame)
        guard let window = parent.makeOverlay(overlay?.view, size: size) as? RecorderWindow,
              let lockWindow = parent.makeOverlay(lock?.view, size: lockFrame.size) as? RecorderWindow else { return nil }
        (self.window, self.lockWindow) = (window, lockWindow)
        lock?.onEvent = { [weak self] name, _ in
            if name == "hold" { self?.hold() }
        }
        overlay?.onEvent = { [weak self] name, _ in
            switch name {
            case "send": self?.stopAndSend()
            case "cancel": self?.cancel()
            case "confirmCancel": self?.confirmCancel()
            default: break
            }
        }
        publishLock(distance: 0)
        lock?.view.layer?.masksToBounds = false
        publishOverlay()
        hud?.view.layer?.masksToBounds = true
        hud?.onEvent = { [weak self] name, _ in
            if name == "left" { self?.onLeft?() }
        }
        statusDisposable.set(combineLatest(recorder.status |> deliverOnMainQueue, recorder.holdpromise.get() |> deliverOnMainQueue).start(next: { [weak self] state, hold in
            if case let .recording(duration) = state {
                if duration > 0, (recorder is ChatRecordingAudioState) {
                    recorder.analyticsRecordingJourney?.started()
                    recorder.analyticsRecordingJourney?.resumed()
                }
                self?.publish(duration: .double(duration), held: .bool(hold))
            }
        }))
        setAttached(bar.window != nil)
        publish()
    }

    private func publishOverlay(peak: Value = .null) {
        overlay?.handle("microphone", [.bool(overlay?.view._mouseInside() == true), .bool(!visible),
                                        .double(window.frame.width), .double(window.frame.height), peak])
    }

    private func stopAndSend() {
        if let recorder = arguments.interaction.presentation.inputRecording?.session {
            let analyticsContext = recorder.analyticsContext ?? Analytics.shared.unresolvedContext()
            let request = recorder.analyticsRecordingJourney?.prepareSubmission(via: .release)
            recorder.stop()
            let data = request?.observingPreparation(recorder.contextBoundData) ?? recorder.contextBoundData
            _ = data.start(next: { [weak chatSession = arguments.chatSession] medias in
                guard let chatSession else {
                    request?.end()
                    return
                }
                chatSession.sendRecordingMediaObserved(medias, analyticsContext: analyticsContext, request: request)
            })
            recorder.closeRecorderModal()
        }
        arguments.interaction.resetRecording()
    }

    private func cancel() {
        if let recorder = arguments.interaction.presentation.inputRecording?.session {
            recorder.analyticsRecordingJourney?.cancel()
            recorder.stop()
            recorder.dispose()
            recorder.closeRecorderModal()
        }
        arguments.interaction.resetRecording()
    }

    private func confirmCancel() {
        let recorder = arguments.interaction.presentation.inputRecording?.session
        recorder?.analyticsRecordingJourney?.step(.openConfirmation)
        let presentation = (recorder?.analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
        LoomAppUI.ask(L.chat.recordingCancel, ok: L.alert.discard, cancel: L.alert.no, for: parent) { [weak self] answer in
            defer { presentation.end() }
            if answer.ok {
                self?.cancel()
            } else {
                self?.arguments.interaction.presentation.inputRecording?.session.analyticsRecordingJourney?.step(.cancelConfirmation)
            }
        }
    }
    
    private var restingOrigin: CGPoint {
        guard let bar else { return window.frame.origin }
        let frame = bar.activeRect ?? bar.bounds
        let anchor = NSMakeRect(frame.maxX - 25, frame.minY + round((frame.height - 1) / 2), 1, 1)
        let rect = parent.convertToScreen(bar.view.convert(anchor, to: nil))
        let radius = window.frame.width / 2
        return NSMakePoint(rect.minX - radius, rect.minY - radius + 1)
    }

    private func publishLock(distance: CGFloat) {
        guard let view = lock?.view else { return }
        lock?.handle("lockProgress", [.double(distance), .double(view.backingScaleFactor), .double(view.frame.width), .double(view.frame.height)])
    }

    private func moveWindow() {
        let location = window.pointerLocation
        let origin = restingOrigin
        window.setFrameOrigin(NSMakePoint(origin.x, max(window.frame.minY - (startMouseLocation.y - location.y), origin.y)))
        publishLock(distance: window.frame.minY - origin.y)
    }

    private func hold() {
        arguments.interaction.presentation.inputRecording?.session.holdpromise.set(true)
        arguments.interaction.presentation.inputRecording?.session.analyticsRecordingJourney?.lock()
        
        let defaultY = restingOrigin.y
        
        overlay?.handle("hold")
        publishOverlay()
        window.slide(by: CGSize(width: 0, height: defaultY - window.frame.minY))
        
        for kind in [PlatformEventKind.mouseDown, .mouseUp, .mouseDragged] { parent.remove(kind, of: self) }
        window.remove(.mouseUp, of: self)
        
        parent.set(.mouseDragged, with: self, priority: .modal) { [weak self] _ in
            self?.publishOverlay()
            return .invoked
        }
        for target in [parent, window] {
            target.set(.mouseDown, with: self, priority: .modal) { [weak self] _ in
                guard LoomModals.find(LoomScreenModal.self) == nil else { return .rejected }
                return self?.finishRecording() ?? .rejected
            }
        }

        parent.detach(lockWindow)
        lock?.handle("leave", [false])
        lockWindow.orderOut(nil)
    }

    private func finishRecording() -> KeyHandlerResult {
        overlay?.handle("finish", [.bool(overlay?.view._mouseInside() == true)])
        return .invoked
    }
    
    private func show() {
        window.setFrameOrigin(restingOrigin)
        lockWindow.setFrameOrigin(NSMakePoint(window.frame.midX - 12.5, window.frame.minY + 160))

        guard let recorder = arguments.interaction.presentation.inputRecording?.session else { return }

        parent.attach(lockWindow)
        parent.attach(window)

        micDisposable.set((recorder.micLevel |> deliverOnMainQueue).start(next: { [weak self] value in
            let now = Date()
            guard let self, now.timeIntervalSince(self.previousTime) > 0.2 else { return }
            self.previousTime = now
            self.publishOverlay(peak: .double(Double(value)))
        }))
       

        for target in [parent, window] {
            target.set(.mouseMoved, with: self, priority: .modal) { [weak self] _ in
                self?.publishOverlay()
                return .invoked
            }
            target.set(.mouseUp, with: self, priority: .modal) { [weak self] _ in self?.finishRecording() ?? .rejected }
        }

        parent.set(.mouseDragged, with: self, priority: .modal) { [weak self] _ in
            guard let self else { return .rejected }
            self.publishOverlay()
            self.moveWindow()
            return .invoked
        }
        parent.set(.mouseDown, with: self, priority: .modal) { _ in .invoked }

        if recorder.autohold {
            lock?.handle("hold")
        }
        self.startMouseLocation = window.pointerLocation

        publishOverlay()
    }
    
    private func hide() {
        micDisposable.set(nil)
        parent.detach(window)
        parent.detach(lockWindow)
        lock?.handle("leave", [true])
        publishOverlay()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, window, lockWindow] in
            guard self?.visible != true else { return }
            window.orderOut(nil)
            lockWindow.orderOut(nil)
        }
        parent.removeAllHandlers(for: self)
        window.removeAllHandlers(for: self)
    }

    func setAttached(_ inWindow: Bool) {
        let attached = inWindow && !removing
        guard visible != attached else { return }
        visible = attached
        if attached {
            show()
            publish(duration: .double(0), held: .bool(false))
        } else {
            hide()
        }
    }

    func remove(animated: Bool, completion: @escaping () -> Void) {
        removing = true
        let finish = { [self] in
            statusDisposable.dispose()
            setAttached(false)
            completion()
        }
        guard animated, let hud else { return finish() }
        onLeft = finish
        hud.handle("leave", [true])
    }

    private func resize(_ size: CGSize) {
        guard hudSize != size else { return }
        hudSize = size
        publish()
    }

    func updateState(_ state: StoryInteraction.State) {
        publish(voice: .bool(state.recordType == .voice))
    }

    private func publish(voice: Value = .null, duration: Value = .null, held: Value = .null) {
        guard let hud else { return }
        hud.handle("recordingStatus", [.double(hud.view.backingScaleFactor), .double(hudSize.width), .double(hudSize.height), voice, duration, held])
    }

    deinit {
        statusDisposable.dispose()
        micDisposable.dispose()
    }
}
