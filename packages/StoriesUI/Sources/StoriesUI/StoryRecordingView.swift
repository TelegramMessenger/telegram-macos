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

final class StoryRecorderOverlayWindowController {
    private let overlay: LoomEmbeddedScreen?
    private var previousTime = Date()
    private let window: OverlayWindow
    private let parent: HandlerWindow
    private let micDisposable = MetaDisposable()
    private var startY: CGFloat = 0
    private let arguments: StoryArguments
    private let lock: LoomEmbeddedScreen?
    private weak var bar: StoryInputBar?
    private let hud: LoomEmbeddedScreen?
    private static var serial = 0
    let key: String
    private(set) lazy var hudControl = hud.map { hud in
        LoomHostedControl(hud.platformView, motion: true) { [weak self] element in self?.resize(element.frame.size) }
    }
    private var hudSize: CGSize
    private let statusDisposable = MetaDisposable()
    private var pointerInside = true
    private var visible = false
    private(set) var removing = false

    init?(bar: StoryInputBar, recorder: ChatRecordingState, arguments: StoryArguments, parent: HandlerWindow, animated: Bool) {
        self.bar = bar
        Self.serial += 1
        key = "storyInput:recording:\(Self.serial)"
        hudSize = (bar.activeRect ?? bar.bounds).size
        let icons = darkAppearance.icons
        let colors = darkAppearance.colors
        let assets = ["storyRecording:voice": icons[.chatOverlayVoiceRecording], "storyRecording:video": icons[.chatOverlayVideoRecording],
                      "storyRecording:fixed": icons[.chatOverlaySendRecording], "storyRecording:arrow": icons[.chatOverlayLockArrowRecording]]
        let images = LoomChainedImageSource(prefix: "storyRecording:") { assets[$0] }
        let sizes = Dictionary(uniqueKeysWithValues: assets.map { key, image in
            (key, Value.record(["name": .string(key), "w": .double(image.backingSize.width), "h": .double(image.backingSize.height)]))
        })
        let palette: Value = .record([
            "accent": .string(colors.accent.storyInputHex), "text": .string(colors.text.storyInputHex), "red": .string(colors.redUI.storyInputHex),
            "background": .string(colors.background.storyInputHex), "ink": .string(colors.accentIcon.storyInputHex),
            "voiceWidth": .double(icons[.chatVoiceRecording].backingSize.width), "videoWidth": .double(icons[.chatVideoRecording].backingSize.width)
        ])
        let isAudio = recorder is ChatRecordingAudioState
        func screen(_ frame: NSRect) -> LoomEmbeddedScreen? {
            guard let environment = InputDataUIHooks.loomEnvironment(darkAppearance) else { return nil }
            return LoomEmbeddedScreen(.bundled(id: "stories.viewer.recording", bundle: .module), environment: environment, account: nil,
                                      frame: frame, state: ["recordingIcons": .record(sizes), "recordingColors": palette,
                                          "recordingAudio": .bool(isAudio), "recordingVoice": .bool(isAudio),
                                          "recordingAnimated": .bool(animated)], images: images)
        }
        hud = screen(hudSize.bounds)
        self.parent = parent
        self.arguments = arguments
        let size = NSMakeSize(120, 120)

        overlay = screen(size.bounds)
        overlay?.platformView.layer?.masksToBounds = true
        overlay?.platformView.layer?.cornerRadius = size.width / 2

        lock = screen(NSMakeRect(0, 0, 26, 50))
        guard let window = Hosts.current.overlayWindow(over: parent, margin: 120) else { return nil }
        self.window = window
        lock?.onEvent = { [weak self] name, _ in
            if name == "held" { self?.hold() }
        }
        overlay?.onEvent = { [weak self] name, _ in
            switch name {
            case "send": self?.stopAndSend()
            case "cancel": self?.arguments.interaction.cancelRecording()
            case "confirmCancel": self?.confirmCancel()
            default: break
            }
        }
        publishLock(distance: 0)
        lock?.platformView.layer?.masksToBounds = false
        publishOverlay()
        hud?.platformView.layer?.masksToBounds = true
        statusDisposable.set(combineLatest(recorder.status |> deliverOnMainQueue, recorder.holdpromise.get() |> deliverOnMainQueue).start(next: { [weak self] state, hold in
            if case let .recording(duration) = state {
                if duration > 0, isAudio {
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
        overlay?.handle("microphone", [.bool(pointerInside), .bool(!visible),
                                        .double(Double(overlay?.platformView.frame.width ?? 0)), .double(Double(overlay?.platformView.frame.height ?? 0)), peak])
    }

    private func stopAndSend() {
        if let recorder = arguments.interaction.presentation.inputRecording {
            let analyticsContext = recorder.analyticsContext ?? Analytics.shared.unresolvedContext()
            let request = recorder.analyticsRecordingJourney?.prepareSubmission(via: .release)
            let send = arguments.recordingSender(analyticsContext)
            recorder.stop()
            let data = request?.observingPreparation(recorder.contextBoundData) ?? recorder.contextBoundData
            _ = data.start(next: { send($0, request) })
            recorder.closeRecorderModal()
        }
        arguments.interaction.resetRecording()
    }

    private func confirmCancel() {
        let recorder = arguments.interaction.presentation.inputRecording
        recorder?.analyticsRecordingJourney?.step(.openConfirmation)
        let presentation = (recorder?.analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
        LoomAppUI.ask(L.chat.recordingCancel, ok: L.alert.discard, cancel: L.alert.no, for: parent) { [weak self] answer in
            defer { presentation.end() }
            if answer.ok {
                self?.arguments.interaction.cancelRecording()
            } else {
                self?.arguments.interaction.presentation.inputRecording?.analyticsRecordingJourney?.step(.cancelConfirmation)
            }
        }
    }
    
    static func frames(over bar: CGRect, rise: CGFloat = 0) -> (mic: CGRect, lock: CGRect) {
        let mic = CGRect(x: bar.maxX - 85, y: bar.minY + round((bar.height - 1) / 2) - 60, width: 120, height: 120)
        return (mic.offsetBy(dx: 0, dy: -rise), CGRect(x: mic.midX - 12.5, y: mic.minY - 90, width: 26, height: 50))
    }

    private var pointerY: CGFloat { bar.map { $0.view.convert(parent.pointerLocation, from: nil).y } ?? startY }

    private func place(_ view: PlatformHost?, _ frame: CGRect) {
        guard let view, let bar, let content = window.contentHost else { return }
        let rect = bar.view.convert(frame, to: nil)
        view.frame = content.rect(CGRect(origin: window.point(rect.origin, from: parent), size: rect.size), fromHost: nil)
    }

    private func placeMic(rise: CGFloat = 0) {
        guard let bar else { return }
        place(overlay?.platformView, Self.frames(over: bar.activeRect ?? bar.bounds, rise: rise).mic)
    }

    private func publishLock(distance: CGFloat) {
        guard let view = lock?.platformView else { return }
        lock?.handle("lockProgress", [.double(distance), .double(view.backingScaleFactor), .double(view.frame.width), .double(view.frame.height)])
    }

    private func moveMic() {
        let rise = max(0, startY - pointerY)
        placeMic(rise: rise)
        publishLock(distance: rise)
    }

    private func hold() {
        arguments.interaction.presentation.inputRecording?.holdpromise.set(true)
        arguments.interaction.presentation.inputRecording?.analyticsRecordingJourney?.lock()

        overlay?.handle("hold")
        publishOverlay()
        placeMic()

        lock?.handle("leave", [false])
        lock?.platformView.removeFromSuperview()
    }

    private var locked: Bool { overlay?.slotValue("locked")?.isTruthy == true }

    private func insideButton(_ event: PlatformInputEvent) -> Bool {
        guard let mic = overlay?.platformView, let location = parent.point(of: event) else { return false }
        let point = mic.convert(window.point(location, from: parent), from: nil)
        return hypot(point.x - mic.bounds.midX, point.y - mic.bounds.midY) <= mic.bounds.width / 2
    }

    func setAttached(_ inWindow: Bool) {
        let attached = inWindow && !removing
        guard visible != attached else { return }
        visible = attached
        guard attached else { return hide() }
        guard let recorder = arguments.interaction.presentation.inputRecording else { return }

        window.attach()
        for view in [lock?.platformView, overlay?.platformView].compactMap({ $0 }) { window.contentHost?.attachSlot(view, below: nil) }
        placeMic()
        if let bar { place(lock?.platformView, Self.frames(over: bar.activeRect ?? bar.bounds).lock) }

        micDisposable.set((recorder.micLevel |> deliverOnMainQueue).start(next: { [weak self] value in
            let now = Date()
            guard let self, now.timeIntervalSince(self.previousTime) > 0.2 else { return }
            self.previousTime = now
            self.publishOverlay(peak: .double(Double(value)))
        }))

        let events: [PlatformEventKind] = [.mouseMoved, .mouseDragged, .mouseDown, .mouseUp]
        for target in [parent, window] {
            for kind in events where kind != .mouseDragged || target === parent {
                target.set(kind, with: self, priority: .modal) { [weak self] event in
                    guard let self else { return .rejected }
                    self.pointerInside = self.insideButton(event)
                    if kind == .mouseMoved || kind == .mouseDragged {
                        self.publishOverlay()
                        if kind == .mouseDragged && !self.locked { self.moveMic() }
                    } else {
                        guard self.arguments.actions?.modalsAbove.allSatisfy({ $0 === self.arguments.recordingPreview }) == true else { return .rejected }
                        guard self.locked == (kind == .mouseDown) else { return kind == .mouseDown ? .invoked : .rejected }
                        self.overlay?.handle("finish", [.bool(self.pointerInside)])
                    }
                    return .invoked
                }
            }
        }
        if recorder.autohold {
            lock?.handle("hold")
        }
        startY = pointerY
        publishOverlay()
        publish(duration: .double(0), held: .bool(false))
    }

    private func hide() {
        micDisposable.set(nil)
        lock?.handle("leave", [true])
        publishOverlay()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, window] in
            guard self?.visible != true else { return }
            window.detach()
        }
        parent.removeAllHandlers(for: self)
        window.removeAllHandlers(for: self)
    }

    func remove(animated: Bool, completion: @escaping () -> Void) {
        removing = true
        setAttached(false)
        statusDisposable.dispose()
        guard animated, let hud else { return completion() }
        hud.onEvent = { name, _ in
            if name == "left" { completion() }
        }
        hud.handle("leave", [true])
    }

    private func resize(_ size: CGSize) {
        guard hudSize != size else { return }
        hudSize = size
        publish()
    }

    private func publish(duration: Value = .null, held: Value = .null) {
        guard let hud else { return }
        hud.handle("recordingStatus", [.double(hud.platformView.backingScaleFactor), .double(hudSize.width), .double(hudSize.height), .null, duration, held])
    }

    deinit {
        statusDisposable.dispose()
        micDisposable.dispose()
    }
}
