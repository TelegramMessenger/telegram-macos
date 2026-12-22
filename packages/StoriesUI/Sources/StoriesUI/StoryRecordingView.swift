import Foundation
import AppAnalytics
import LoomAppKit; import FoundationUtils; import Colors
import SwiftSignalKit
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme


final class StoryRecorderOverlayWindowController: NSObject {
    private let overlay: LoomEmbeddedScreen?
    private var previousTime = Date()
    private let window: Window
    private let parent: Window
    private let micDisposable = MetaDisposable()
    private var startMouseLocation: NSPoint = .zero
    private let lockWindow: Window
    private let arguments: StoryArguments
    private let lock: LoomEmbeddedScreen?
    private weak var bar: StoryInputBar?
    private let hud: LoomEmbeddedScreen?
    private let statusDisposable = MetaDisposable()
    private var visible = false
    private(set) var removing = false

    init(bar: StoryInputBar, recorder: any StoryRecordingSession, state: StoryInteraction.State, arguments: StoryArguments, animated: Bool) {
        self.bar = bar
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
            guard let environment = InputDataUIHooks.shared.loomEnvironment(darkAppearance) else { return nil }
            return LoomEmbeddedScreen(.bundled(id: "stories.viewer.recording", bundle: .module), environment: environment, account: nil,
                                      frame: frame, state: ["recordingIcons": .record(sizes), "recordingColors": palette,
                                          "recordingAudio": .bool(recorder.isAudio), "recordingVoice": .bool(state.recordType == .voice),
                                          "recordingAnimated": .bool(animated)], images: images)
        }
        hud = screen(bar.bounds)
        parent = arguments.context.window
        self.arguments = arguments
        let size = NSMakeSize(120, 120)

        window = Window(contentRect: NSMakeRect(0, 0, size.width, size.height), styleMask: [], backing: .buffered, defer: true)
        window.backgroundColor = .clear
        overlay = screen(size.bounds)
        if let view = overlay?.view {
            window.contentView = view
        }
        window.contentView?.wantsLayer = true
        window.contentView?.layer?.masksToBounds = true
        window.contentView?.layer?.cornerRadius = size.width / 2

        let lockFrame = NSMakeRect(0, 0, 26, 50)
        lockWindow = Window(contentRect: lockFrame, styleMask: [], backing: .buffered, defer: true)
        lockWindow.backgroundColor = .clear
        lock = screen(lockFrame)
        super.init()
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
        if let view = lock?.view {
            view.autoresizingMask = [.width, .height]
            view.layer?.masksToBounds = false
            lockWindow.contentView?.addSubview(view)
        }
        publishOverlay()
        if let view = hud?.view {
            view.layer?.masksToBounds = true
            bar.view.addSubview(view)
        }
        statusDisposable.set(combineLatest(recorder.status |> deliverOnMainQueue, recorder.holdUpdates |> deliverOnMainQueue).start(next: { [weak self] state, hold in
            if case let .recording(duration) = state {
                if duration > 0, recorder.isAudio {
                    recorder.analyticsRecordingJourney?.started()
                    recorder.analyticsRecordingJourney?.resumed()
                }
                self?.publish(duration: .double(duration), held: .bool(hold))
            }
        }))
        setAttached(bar.view.window is Window)
        resize(bar.activeRect ?? bar.bounds)
    }

    private func publishOverlay(peak: Value = .null) {
        overlay?.handle("microphone", [.bool(window.contentView?._mouseInside() == true), .bool(!visible),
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
            StoriesHooks.shared.closeStoryVideoRecorder()
        }
        arguments.interaction.resetRecording()
    }

    private func cancel() {
        if let recorder = arguments.interaction.presentation.inputRecording?.session {
            recorder.analyticsRecordingJourney?.cancel()
            recorder.stop()
            recorder.dispose()
            StoriesHooks.shared.closeStoryVideoRecorder()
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
        let frame = hud?.view.frame ?? bar.activeRect ?? bar.bounds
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
        let location = window.mouseLocationOutsideOfEventStream
        let origin = restingOrigin
        window.setFrameOrigin(NSMakePoint(origin.x, max(window.frame.minY - (startMouseLocation.y - location.y), origin.y)))
        publishLock(distance: window.frame.minY - origin.y)
    }

    private func hold() {
        arguments.interaction.presentation.inputRecording?.session.setHold(true)
        arguments.interaction.presentation.inputRecording?.session.analyticsRecordingJourney?.lock()
        
        let defaultY = restingOrigin.y
        
        overlay?.handle("hold")
        publishOverlay()
        window.animator().setFrame(window.frame.offsetBy(dx: 0, dy: -(window.frame.minY - defaultY)), display: true)
        
        parent.remove(object: self, for: .mouseDown)
        parent.remove(object: self, for: .mouseUp)
        parent.remove(object: self, for: .mouseDragged)
        window.remove(object: self, for: .mouseUp)
        
        parent.set(mouseHandler: { [weak self] _ in
            self?.publishOverlay()
            return .invoked
        }, with: self, for: .mouseDragged, priority: .modal)
        for target in [parent, window] {
            target.set(mouseHandler: { [weak self] _ in
                guard LoomModals.find(LoomScreenModal.self) == nil else { return .rejected }
                return self?.finishRecording() ?? .rejected
            }, with: self, for: .mouseDown, priority: .modal)
        }

        parent.removeChildWindow(lockWindow)
        lock?.view._change(opacity: 0, animated: false)
        lockWindow.orderOut(nil)
    }

    private func finishRecording() -> KeyHandlerResult {
        overlay?.handle("finish", [.bool(window.contentView?._mouseInside() == true)])
        return .invoked
    }
    
    private func show() {
        window.setFrameOrigin(restingOrigin)
        lockWindow.setFrameOrigin(NSMakePoint(window.frame.midX - 12.5, window.frame.minY + 160))

        guard let recorder = arguments.interaction.presentation.inputRecording?.session else { return }

        parent.addChildWindow(lockWindow, ordered: .above)
        parent.addChildWindow(window, ordered: .above)

        micDisposable.set((recorder.micLevel |> deliverOnMainQueue).start(next: { [weak self] value in
            let now = Date()
            guard let self, now.timeIntervalSince(self.previousTime) > 0.2 else { return }
            self.previousTime = now
            self.publishOverlay(peak: .double(Double(value)))
        }))
       

        for target in [parent, window] {
            target.set(mouseHandler: { [weak self] _ in
                self?.publishOverlay()
                return .invoked
            }, with: self, for: .mouseMoved, priority: .modal)
            target.set(mouseHandler: { [weak self] _ in
                self?.finishRecording() ?? .rejected
            }, with: self, for: .mouseUp, priority: .modal)
        }

        parent.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let `self` = self else {return .rejected}
            self.publishOverlay()
            self.moveWindow()
            return .invoked
        }, with: self, for: .mouseDragged, priority: .modal)
        
        parent.set(mouseHandler: { _ in .invoked }, with: self, for: .mouseDown, priority: .modal)

        if recorder.autohold {
            lock?.handle("hold")
        }
        self.startMouseLocation = window.mouseLocationOutsideOfEventStream

        publishOverlay()
    }
    
    private func hide() {
        micDisposable.set(nil)
        parent.removeChildWindow(window)
        parent.removeChildWindow(lockWindow)
        lockWindow.contentView?._change(opacity: 0, animated: true)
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
        guard animated, let view = hud?.view, view.layer != nil else {
            finish()
            hud?.view.removeFromSuperview()
            return
        }
        performSubviewRemoval(view, animated: true, completed: { _ in finish() })
    }

    func resize(_ frame: CGRect) {
        guard let view = hud?.view, view.frame != frame else { return }
        view.frame = frame
        publish()
    }

    func updateState(_ state: StoryInteraction.State) {
        publish(voice: .bool(state.recordType == .voice))
    }

    private func publish(voice: Value = .null, duration: Value = .null, held: Value = .null) {
        guard let view = hud?.view else { return }
        hud?.handle("recordingStatus", [.double(view.backingScaleFactor), .double(view.frame.width), .double(view.frame.height), voice, duration, held])
    }

    deinit {
        statusDisposable.dispose()
        micDisposable.dispose()
    }
}
